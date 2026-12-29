#pragma once
#include <QString>
#include <QVariantMap>
#include <optional>
#include <vector>

struct Picture {
    int id = 0;
    QString path;
    QString camera;
    qint64 modified = 0;   // file time, ms since the epoch
    qint64 created = 0;    // the same; the time of change where the disk does not know it
    qint64 bytes = 0;
    int width = 0;         // as seen, after the orientation mark
    int height = 0;
    qint64 taken = 0;      // wall clock time at the place, ms as if it were UTC
    bool takenFromFile = false; // no date in the picture, the file date is used
    bool starred = false;
    bool missing = false;

    double aspect() const { return width > 0 && height > 0 ? double(width) / height : 1.0; }
    QString name() const { return path.section(QLatin1Char('/'), -1); }
    QString kind() const
    {
        const QString s = path.section(QLatin1Char('.'), -1).toLower();
        return s == u"jpeg" ? QStringLiteral("jpg") : s == u"tif" ? QStringLiteral("tiff") : s == u"heif" ? QStringLiteral("heic") : s;
    }
    QString folder() const { return path.section(QLatin1Char('/'), 0, -2); }
};

struct Album {
    int id = 0;
    int parent = 0; // 0 = top
    QString name;
    int cover = 0;  // a picture, 0 = the program picks one
    bool starred = false;
    bool ownOrder = false;
    std::optional<QVariantMap> rule; // a smart album: filter, search and within, the place it was made in
};
