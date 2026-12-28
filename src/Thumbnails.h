#pragma once
#include <QQuickAsyncImageProvider>
#include <QThreadPool>
#include <atomic>

// image://picture/<t|f>/<pixels>/<file time>/<path in base64url>
// t = small picture kept on disk, f = the picture itself, at most <pixels> on the longer side.
class Thumbnails : public QQuickAsyncImageProvider
{
public:
    explicit Thumbnails(const QString &cacheFolder);
    ~Thumbnails() override;
    QQuickImageResponse *requestImageResponse(const QString &id, const QSize &) override;

    static QString url(bool full, int pixels, qint64 modified, const QString &path);
    static QImage decode(const QString &path, int pixels, QString *error);
    // Keeps the folder under the limit, oldest files first.
    static void prune(const QString &folder, qint64 limit);

private:
    QString m_folder;
    QThreadPool m_small, m_large;
    std::atomic<int> m_turn = 0;
};
