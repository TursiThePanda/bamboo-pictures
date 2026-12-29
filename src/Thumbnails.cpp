#include "Thumbnails.h"
#include <QColorSpace>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QImageReader>
#include <QSaveFile>
#include <QSemaphore>
#include <QSemaphoreReleaser>
#include <algorithm>
#include <memory>

namespace {
class Response : public QQuickImageResponse
{
public:
    QImage image;
    QString problem;
    std::shared_ptr<std::atomic<bool>> stop = std::make_shared<std::atomic<bool>>(false);
    QQuickTextureFactory *textureFactory() const override { return QQuickTextureFactory::textureFactoryForImage(image); }
    QString errorString() const override { return problem; }
    void cancel() override { *stop = true; }
};
}

// Megabytes that all threads together may use for pictures being read: sixteen large TIFFs at once would take all memory.
static constexpr int budget = 1024;
static QSemaphore memory(budget);

Thumbnails::Thumbnails(const QString &folder) : m_folder(folder)
{
    QDir().mkpath(folder);
    m_small.setMaxThreadCount(std::max(2, QThread::idealThreadCount() - 2));
    m_large.setMaxThreadCount(2);
}

Thumbnails::~Thumbnails()
{
    m_small.clear();
    m_large.clear();
    m_small.waitForDone();
    m_large.waitForDone();
}

QString Thumbnails::url(bool full, int pixels, qint64 modified, const QString &path)
{
    const QByteArray p = path.toUtf8().toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
    return QStringLiteral("image://picture/%1/%2/%3/%4").arg(full ? u'f' : u't').arg(pixels).arg(modified).arg(QLatin1StringView(p));
}

QImage Thumbnails::decode(const QString &path, int pixels, QString *error)
{
    QImageReader reader(path);
    reader.setDecideFormatFromContent(true);
    reader.setAutoTransform(true);
    QSize size = reader.size();
    size.setHeight(std::abs(size.height())); // a BMP stored from the top down has it negative
    if (size.isValid() && std::max(size.width(), size.height()) > pixels)
        reader.setScaledSize(size.scaled(pixels, pixels, Qt::KeepAspectRatio).expandedTo({1, 1}));
    // JPEG is made smaller while it is read, the others are read whole first.
    const QSize whole = reader.format() == "jpeg" && reader.scaledSize().isValid() ? reader.scaledSize() : size;
    const int need = whole.isValid() ? int(std::clamp<qint64>(qint64(whole.width()) * whole.height() * 4 >> 20, 1, budget)) : 64;
    memory.acquire(need);
    const QSemaphoreReleaser done(memory, need);
    QImage image = reader.read();
    if (image.isNull()) {
        if (error) *error = reader.errorString();
        return {};
    }
    if (std::max(image.width(), image.height()) > pixels) image = image.scaled(pixels, pixels, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (image.colorSpace().isValid() && image.colorSpace() != QColorSpace(QColorSpace::SRgb)) image.convertToColorSpace(QColorSpace(QColorSpace::SRgb));
    image.convertTo(image.hasAlphaChannel() ? QImage::Format_RGBA8888_Premultiplied : QImage::Format_RGBX8888);
    return image;
}

QQuickImageResponse *Thumbnails::requestImageResponse(const QString &id, const QSize &)
{
    auto *response = new Response;
    const QStringList part = id.split(u'/');
    const bool full = part.value(0) == u"f";
    const int pixels = std::clamp(part.value(1).toInt(), 16, 16384);
    const QString path = QString::fromUtf8(QByteArray::fromBase64(part.value(3).toLatin1(), QByteArray::Base64UrlEncoding));
    const QByteArray key = QCryptographicHash::hash(("1/" + id).toUtf8(), QCryptographicHash::Sha1).toHex();
    const QString base = m_folder + u'/' + QLatin1StringView(key.first(2));

    // The newest request goes first: after a fast scroll the visible tiles must not wait for those already gone.
    (full ? m_large : m_small).start([=, stop = response->stop] {
        if (!*stop) {
            const QString file = base + u'/' + QLatin1StringView(key);
            if (!full) {
                QImageReader cached(file);
                cached.setDecideFormatFromContent(true);
                if (QFile::exists(file)) response->image = cached.read();
            }
            if (response->image.isNull()) {
                response->image = decode(path, pixels, &response->problem);
                if (!full && !response->image.isNull()) {
                    QDir().mkpath(base);
                    QSaveFile out(file);
                    if (out.open(QIODevice::WriteOnly) && response->image.save(&out, response->image.hasAlphaChannel() ? "PNG" : "JPEG", response->image.hasAlphaChannel() ? -1 : 88))
                        out.commit();
                }
            }
        }
        emit response->finished();
    }, m_turn++);
    return response;
}

QImage Dragged::requestImage(const QString &id, QSize *size, const QSize &)
{
    // The tile was on the screen, so its small picture lies in one of the sizes on the disk. Nothing is decoded here.
    QImage image;
    for (const int pixels : Thumbnails::sizes) {
        const QByteArray key = QCryptographicHash::hash(QStringLiteral("1/t/%1/%2").arg(pixels).arg(id).toUtf8(), QCryptographicHash::Sha1).toHex();
        QImageReader cached(m_folder + u'/' + QLatin1StringView(key.first(2)) + u'/' + QLatin1StringView(key));
        cached.setDecideFormatFromContent(true);
        if (cached.canRead()) image = cached.read();
        if (!image.isNull()) break;
    }
    if (image.isNull()) { image = QImage(96, 72, QImage::Format_RGBA8888_Premultiplied); image.fill(QColor(128, 128, 128, 160)); }
    image = image.scaled(160, 160, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (size) *size = image.size();
    return image;
}

void Thumbnails::follow(const QString &folder, const QString &from, const QString &to, qint64 modified)
{
    for (const int pixels : sizes) {
        const auto file = [&](const QString &path) {
            const QByteArray key = QCryptographicHash::hash(("1/" + url(false, pixels, modified, path).section(u'/', 3)).toUtf8(), QCryptographicHash::Sha1).toHex();
            return folder + u'/' + QLatin1StringView(key.first(2)) + u'/' + QLatin1StringView(key);
        };
        const QString old = file(from), now = file(to);
        if (!QFile::exists(old)) continue;
        QDir().mkpath(QFileInfo(now).path());
        QFile::remove(now);
        QFile::rename(old, now);
    }
}

void Thumbnails::prune(const QString &folder, qint64 limit)
{
    std::vector<QFileInfo> files;
    qint64 sum = 0;
    for (QDirIterator it(folder, QDir::Files, QDirIterator::Subdirectories); it.hasNext();) {
        files.push_back(it.nextFileInfo());
        sum += files.back().size();
    }
    if (sum <= limit) return;
    std::sort(files.begin(), files.end(), [](const QFileInfo &a, const QFileInfo &b) { return a.lastModified() < b.lastModified(); });
    for (const QFileInfo &f : files) {
        if (sum <= limit * 9 / 10) break;
        if (QFile::remove(f.filePath())) sum -= f.size();
    }
}
