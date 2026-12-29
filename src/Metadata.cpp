#include "Metadata.h"
#include "Grouping.h"
#include <QDateTime>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QTimeZone>
#include <exiv2/exiv2.hpp>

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


void Metadata::read(Picture &p)
{
    QFile file(p.path);
    p.shut = !file.open(QIODevice::ReadOnly);
    QImageReader reader(&file);
    reader.setDecideFormatFromContent(true); // a JPEG named .png still opens
    QSize size = reader.size();
    if (size.isValid() && (reader.transformation() & QImageIOHandler::TransformationRotate90)) size.transpose();
    if (size.width() > 0 && size.height() < 0) size.setHeight(-size.height()); // a BMP stored from the top down
    p.width = size.isValid() ? size.width() : 0;
    p.height = size.isValid() ? size.height() : 0;
    if (!p.width && !p.shut) p.shut = file.error() != QFileDevice::NoError || !QFileInfo::exists(p.path); // the disk went away meanwhile
    file.close();
    p.camera.clear();
    p.takenFromFile = true;
    p.taken = Grouping::wallClock(p.modified);

    try {
#if defined(Q_OS_WIN)
        auto image = Exiv2::ImageFactory::open(p.path.toUtf8().toStdString());
#else
        auto image = Exiv2::ImageFactory::open(QFile::encodeName(p.path).toStdString());
#endif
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
