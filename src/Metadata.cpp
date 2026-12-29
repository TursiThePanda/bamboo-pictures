#include "Metadata.h"
#include "Decoder.h"
#include "Grouping.h"
#include <QDateTime>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QTimeZone>
#include <exiv2/exiv2.hpp>
#include <libheif/heif.h>
#include <memory>

void Metadata::init()
{
    Exiv2::XmpParser::initialize();
    Exiv2::LogMsg::setLevel(Exiv2::LogMsg::mute);
    suffixes();
}

const QStringList &Metadata::suffixes()
{
    static const QStringList list = [] {
        const QStringList wanted = {"jpg", "jpeg", "png", "heic", "heif", "avif", "webp", "tif", "tiff", "gif", "bmp", "jxl",
                                    "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"};
        const auto can = QImageReader::supportedImageFormats();
        QStringList out;
        for (const QString &s : wanted)
            if (can.contains(s.toLatin1())) out << s;
        return out;
    }();
    return list;
}

QByteArray Metadata::format(const QByteArray &b, const QString &name)
{
    const QByteArray suffix = QFileInfo(name).suffix().toLower().toLatin1();
    static const QList<QByteArray> raw = {"dng", "cr2", "nef", "arw", "orf", "rw2"};
    if (b.startsWith("\xff\xd8\xff")) return "jpeg";
    if (b.startsWith("\x89PNG\r\n")) return "png";
    if (b.startsWith("GIF8")) return "gif";
    if (b.startsWith("RIFF") && b.mid(8, 4) == "WEBP") return "webp";
    if (b.startsWith("\xff\x0a") || b.startsWith(QByteArray("\0\0\0\x0cJXL ", 8))) return "jxl";
    if (b.startsWith("FUJIFILMCCD-RAW")) return "raf";
    if (b.mid(4, 4) == "ftyp") {
        const QByteArray brand = b.mid(8, 4);
        if (brand == "crx ") return "cr3";
        if (brand == "avif" || brand == "avis") return "avif";
        if (brand == "heic" || brand == "heix") return "heic";
        return {}; // mif1 and others can be both
    }
    if (b.startsWith("II") || b.startsWith("MM")) {
        if (raw.contains(suffix)) return suffix;
        if (b.startsWith(QByteArray("II*\0", 4)) || b.startsWith(QByteArray("MM\0*", 4))) return "tiff";
    }
    if (b.startsWith("BM")) return "bmp";
    return {};
}

void Metadata::prepare(QImageReader &reader, QIODevice &file, const QString &name)
{
    static const QList<QByteArray> known = QImageReader::supportedImageFormats();
    const QByteArray f = format(file.peek(64), name);
    reader.setDevice(&file);
    if (known.contains(f)) {
        reader.setFormat(f);
        reader.setAutoDetectImageFormat(false);
    } else reader.setDecideFormatFromContent(true); // a JPEG named .png still opens
}

QSize Metadata::size(const QImageReader &reader, QIODevice &file)
{
    if (reader.format() != "heic" && reader.format() != "heif") return reader.size();
    static const heif_reader io = [] {
        heif_reader r{};
        r.reader_api_version = 1;
        r.get_position = [](void *f) -> int64_t { return static_cast<QIODevice *>(f)->pos(); };
        r.read = [](void *to, size_t n, void *f) -> int { return static_cast<QIODevice *>(f)->read(static_cast<char *>(to), qint64(n)) == qint64(n) ? 0 : 1; };
        r.seek = [](int64_t at, void *f) -> int { return static_cast<QIODevice *>(f)->seek(at) ? 0 : 1; };
        r.wait_for_file_size = [](int64_t n, void *f) { return n <= static_cast<QIODevice *>(f)->size() ? heif_reader_grow_status_size_reached : heif_reader_grow_status_size_beyond_eof; };
        return r;
    }();
    const std::unique_ptr<heif_context, void (*)(heif_context *)> heif(heif_context_alloc(), heif_context_free);
    heif_image_handle *first = nullptr;
    QSize size;
    if (heif && !heif_context_read_from_reader(heif.get(), &io, &file, nullptr).code && !heif_context_get_primary_image_handle(heif.get(), &first).code) {
        size = {heif_image_handle_get_width(first), heif_image_handle_get_height(first)};
        heif_image_handle_release(first);
    }
    file.seek(0);
    return size;
}

// An open file for Exiv2, which otherwise wants a path. Only for reading.
namespace {
class Source : public Exiv2::BasicIo
{
public:
    explicit Source(QFile &f) : m_file(f) { m_file.seek(0); }
    ~Source() override { munmap(); }
    int open() override { m_end = false; return m_file.seek(0) ? 0 : 1; }
    int close() override { return munmap(); }
    size_t write(const Exiv2::byte *, size_t) override { return 0; }
    size_t write(BasicIo &) override { return 0; }
    int putb(Exiv2::byte) override { return EOF; }
    Exiv2::DataBuf read(size_t n) override
    {
        n = std::min(n, size());
        Exiv2::DataBuf out(n);
        out.resize(read(out.data(), n));
        return out;
    }
    size_t read(Exiv2::byte *to, size_t n) override
    {
        const qint64 got = std::max<qint64>(0, m_file.read(reinterpret_cast<char *>(to), qint64(n)));
        m_end = m_end || size_t(got) < n;
        return size_t(got);
    }
    int getb() override { Exiv2::byte b; return read(&b, 1) == 1 ? b : EOF; }
    void transfer(BasicIo &) override { throw Exiv2::Error(Exiv2::ErrorCode::kerErrorMessage, "read only"); }
    int seek(int64_t by, Position from) override
    {
        const qint64 to = by + (from == cur ? m_file.pos() : from == end ? m_file.size() : 0);
        m_end = false;
        return to >= 0 && m_file.seek(to) ? 0 : 1;
    }
    Exiv2::byte *mmap(bool) override
    {
        if (!m_map) m_map = m_file.map(0, m_file.size(), QFileDevice::MapPrivateOption);
        if (!m_map) throw Exiv2::Error(Exiv2::ErrorCode::kerErrorMessage, "not mapped");
        return m_map;
    }
    int munmap() override { if (m_map) m_file.unmap(m_map); m_map = nullptr; return 0; }
    size_t tell() const override { return size_t(m_file.pos()); }
    size_t size() const override { return size_t(m_file.size()); }
    bool isopen() const override { return true; }
    int error() const override { return m_file.error() != QFileDevice::NoError; }
    bool eof() const override { return m_end; }
    const std::string &path() const noexcept override { static const std::string none; return none; }
    void populateFakeData() override {}

private:
    QFile &m_file;
    Exiv2::byte *m_map = nullptr;
    bool m_end = false;
};
}

void Metadata::read(Picture &p)
{
    QFile file(p.path);
    p.shut = !file.open(QIODevice::ReadOnly);
    p.width = p.height = 0;
    p.camera.clear();
    p.takenFromFile = true;
    p.taken = Grouping::wallClock(p.modified);
    if (p.shut) return;
    if (!Decoder::on()) readFrom(file, p);
    else if (Decoder::info(file, p) == Decoder::NotAsked) p.shut = true;
    if (!p.width && !p.shut) p.shut = !QFileInfo::exists(p.path); // the disk went away meanwhile
}

void Metadata::readFrom(QFile &file, Picture &p)
{
    QImageReader reader;
    prepare(reader, file, p.path);
    QSize size = Metadata::size(reader, file);
    if (size.isValid() && (reader.transformation() & QImageIOHandler::TransformationRotate90)) size.transpose();
    if (size.width() > 0 && size.height() < 0) size.setHeight(-size.height()); // a BMP stored from the top down
    p.width = size.isValid() ? size.width() : 0;
    p.height = size.isValid() ? size.height() : 0;
    p.shut = !p.width && file.error() != QFileDevice::NoError;
    p.camera.clear();
    p.takenFromFile = true;
    p.taken = Grouping::wallClock(p.modified);

    try {
        auto image = Exiv2::ImageFactory::open(std::make_unique<Source>(file));
        if (!image) return;
        image->readMetadata();
        const auto &exif = image->exifData();
        auto text = [&](const char *key) {
            auto it = exif.findKey(Exiv2::ExifKey(key));
            return it == exif.end() ? QString() : QString::fromStdString(it->toString()).trimmed();
        };
        for (const char *key : {"Exif.Photo.DateTimeOriginal", "Exif.Photo.DateTimeDigitized", "Exif.Image.DateTime"}) {
            QDateTime t = QDateTime::fromString(text(key).left(19), QStringLiteral("yyyy:MM:dd HH:mm:ss"));
            if (!t.isValid() || t.date().year() < 1826) continue;
            t.setTimeZone(QTimeZone::UTC);
            p.taken = t.toMSecsSinceEpoch();
            p.takenFromFile = false;
            break;
        }
        const QString make = text("Exif.Image.Make"), model = text("Exif.Image.Model");
        p.camera = model.startsWith(make, Qt::CaseInsensitive) || make.isEmpty() ? model : (make + u' ' + model).trimmed();
    } catch (const std::exception &) {
        // No metadata, or a format Exiv2 does not know: the file date stays.
    }
}
