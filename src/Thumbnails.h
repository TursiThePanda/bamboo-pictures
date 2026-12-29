#pragma once
#include <QQuickAsyncImageProvider>
#include <QThreadPool>
#include <atomic>

// image://picture/<t|f>/<pixels>/<file time>/<path in base64url>
// t = small picture kept on disk, f = the picture itself, at most <pixels> on the longer side.
class QFile;

class Thumbnails : public QQuickAsyncImageProvider
{
public:
    explicit Thumbnails(const QString &cacheFolder);
    ~Thumbnails() override;
    QQuickImageResponse *requestImageResponse(const QString &id, const QSize &) override;

    static QString url(bool full, int pixels, qint64 modified, const QString &path);
    static constexpr int sizes[] = {320, 640, 1280}; // of the small pictures, longer side
    static QImage decodeFrom(QFile &file, const QString &name, int pixels, QString *error); // here, from an open file
    static QImage decode(const QString &path, int pixels, QString *error);
    // Keeps the folder under the limit, oldest files first.
    // The small pictures of files that have another path now.
    static void follow(const QString &folder, const QString &from, const QString &to, qint64 modified);
    static void prune(const QString &folder, qint64 limit);

private:
    QString m_folder;
    QThreadPool m_small, m_large;
    std::atomic<int> m_turn = 0;
};

// image://dragged/<file time>/<path in base64url>
// What hangs on the mouse while a picture is dragged out. Ready at once, because a drag does not wait for its picture.
// It is not taken from the window: Item.grabToImage never answers on some Windows machines.
class Dragged : public QQuickImageProvider
{
public:
    explicit Dragged(const QString &cacheFolder) : QQuickImageProvider(QQuickImageProvider::Image), m_folder(cacheFolder) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &) override;

private:
    QString m_folder;
};
