#pragma once
#include "Picture.h"
#include <QHash>
#include <QSet>
#include <QSqlDatabase>
#include <functional>

// The index on disk. It holds references and marks only, never a picture. Used from the main thread.
class Store
{
public:
    ~Store();
    bool open(const QString &folder, QString *error);

    std::vector<Picture> pictures();
    QStringList roots();
    std::vector<Album> albums();
    QHash<int, QSet<int>> albumPictures();
    std::vector<int> order(int album); // its own order
    QSet<QString> starredFolders();

    // Each answers whether it was written. If not, nothing of it was, and takeError says why.
    bool setRoot(const QString &path, bool on);
    // A folder that is being renamed on the disk is written down first, so that the program can end in the middle of it.
    bool startMove(const QString &from, const QString &to);
    bool forgetMove(const QString &from);
    std::vector<std::pair<QString, QString>> openMoves();
    // Everything that knows the folder or something in it by its path. Ids stay, and with them stars, albums and covers.
    bool moveFolder(const QString &from, const QString &to);
    // Pictures found again under another path: the id they had, and the row that a scan made for the new path.
    bool movePictures(const std::vector<std::pair<int, Picture>> &moved);
    bool save(std::vector<Picture> &pictures); // new ones get their id
    bool setCreated(const std::vector<std::pair<int, qint64>> &times); // id and time
    bool setMissing(const std::vector<int> &ids, bool missing);
    bool setStarred(const std::vector<int> &ids, bool starred);

    int addAlbum(const QString &name, int parent, const QVariantMap *rule = nullptr); // 0 = not written
    bool renameAlbum(int id, const QString &name);
    bool deleteAlbums(const std::vector<int> &ids);
    bool setRule(int album, const QVariantMap &rule);
    bool setCover(int album, int picture);
    bool setAlbumStarred(int album, bool on);
    bool setFolderStarred(const QString &path, bool on);
    bool setOwnOrder(int album, bool on);
    bool setOrder(int album, const std::vector<int> &pictures);
    bool setInAlbums(const std::vector<int> &albums, const std::vector<int> &ids, bool in);

    QString takeError();                  // of a write or a read since the last call
    bool made() const { return m_made; }  // there was no library in the folder

private:
    bool prepare(const QString &folder);
    bool fail(const QSqlError &e);
    bool clearTwins();
    bool joinTwins();
    bool change(const std::function<bool()> &work);
    bool each(const QString &sql, const QList<QVariantList> &rows);
    QString m_error;
    bool m_made = false;
    bool run(const QString &sql, const QVariantList &values = {});
    QSqlDatabase m_db;
    QString m_name;
};
