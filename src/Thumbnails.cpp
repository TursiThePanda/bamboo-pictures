#include "Thumbnails.h"
#include "Decoder.h"
#include "Metadata.h"
#include <QColorSpace>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QImageReader>
#include <QMutex>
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
    // What a worker holds instead of the response. The engine deletes a response in its own thread as soon as it hears finished(), so
    // a worker that emits it stands in an object that is going away, and the program crashed once in some thirty fast scrolls.
    // Here the response emits it itself, in the thread it lives in.
    struct Line {
        std::atomic<bool> stop = false;
        QMutex lock;
        Response *to;
        explicit Line(Response *r) : to(r) {}
        void done(QImage image, QString problem)
        {
            const QMutexLocker hold(&lock);
            if (!to) return;
            QMetaObject::invokeMethod(to, [r = to, image = std::move(image), problem = std::move(problem)]() mutable {
                r->image = std::move(image);
                r->problem = std::move(problem);
                emit r->finished();
            }, Qt::QueuedConnection);
        }
    };
    const std::shared_ptr<Line> line = std::make_shared<Line>(this);
    ~Response() override { const QMutexLocker hold(&line->lock); line->to = nullptr; }
    QQuickTextureFactory *textureFactory() const override { return QQuickTextureFactory::textureFactoryForImage(image); }
    QString errorString() const override { return problem; }
    void cancel() override { line->stop = true; }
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
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error) *error = file.errorString();
        return {};
    }
    return Decoder::on() ? Decoder::image(file, path.section(u'/', -1), pixels, error) : decodeFrom(file, path, pixels, error);
}

QImage Thumbnails::decodeFrom(QFile &file, const QString &name, int pixels, QString *error)
{
    QImageReader reader;
    Metadata::prepare(reader, file, name);
    reader.setAutoTransform(true);
    QSize size = Metadata::size(reader, file);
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
    (full ? m_large : m_small).start([=, line = response->line] {
        QImage image;
        QString problem;
        if (!line->stop) {
            const QString file = base + u'/' + QLatin1StringView(key);
            if (!full) {
                if (QFile saved(file); saved.open(QIODevice::ReadOnly)) {
                    QImageReader cached;
                    Metadata::prepare(cached, saved, file);
                    image = cached.read();
                }
            }
            if (image.isNull()) {
                image = decode(path, pixels, &problem);
                if (!full && !image.isNull()) {
                    QDir().mkpath(base);
                    QSaveFile out(file);
                    if (out.open(QIODevice::WriteOnly) && image.save(&out, image.hasAlphaChannel() ? "PNG" : "JPEG", image.hasAlphaChannel() ? -1 : 88))
                        out.commit();
                }
            }
        }
        line->done(std::move(image), std::move(problem));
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
