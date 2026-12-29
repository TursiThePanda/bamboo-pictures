#pragma once
#include <QString>
#include <QVariantMap>
#include <optional>
#include <vector>

// The folder of a file or of a folder. The top of a disk keeps its slash: "/" and "E:/".
inline QString folderOf(const QString &path)
{
    const qsizetype i = path.lastIndexOf(QLatin1Char('/'));
    if (i < 0) return {};
    return path.left(i == 0 || (i == 2 && path[1] == QLatin1Char(':')) ? i + 1 : i);
}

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
    bool shut = false;     // the file did not open; not kept
    int seen = 0;       // the last scan of this run that found the file; not kept

    double aspect() const { return width > 0 && height > 0 ? double(width) / height : 1.0; }
    QString name() const { return path.section(QLatin1Char('/'), -1); }
    QString kind() const
    {
        const QString s = path.section(QLatin1Char('.'), -1).toLower();
        return s == u"jpeg" ? QStringLiteral("jpg") : s == u"tif" ? QStringLiteral("tiff") : s == u"heif" ? QStringLiteral("heic") : s;
    }
    QString folder() const { return folderOf(path); }
};

// Of the content of a file, for finding copies. They hold as long as its size and time do.
struct Sum {
    QByteArray head, whole; // whole only when another file has the same size and head
    qint64 bytes = 0, modified = 0;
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
