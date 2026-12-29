#pragma once
#include "Picture.h"
#include <QHash>
#include <QSet>
#include <QSqlDatabase>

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

    void setRoot(const QString &path, bool on);
    void save(std::vector<Picture> &pictures); // new ones get their id
    void setCreated(const std::vector<std::pair<int, qint64>> &times); // id and time
    void setMissing(const std::vector<int> &ids, bool missing);
    void setStarred(const std::vector<int> &ids, bool starred);

    int addAlbum(const QString &name, int parent);
    void renameAlbum(int id, const QString &name);
    void deleteAlbums(const std::vector<int> &ids);
    void setRule(int album, const QVariantMap &rule);
    void setCover(int album, int picture);
    void setAlbumStarred(int album, bool on);
    void setFolderStarred(const QString &path, bool on);
    void setOwnOrder(int album, bool on);
    void setOrder(int album, const std::vector<int> &pictures);
    void setInAlbum(int album, const std::vector<int> &ids, bool in);

private:
    bool run(const QString &sql, const QVariantList &values = {});
    QSqlDatabase m_db;
    QString m_name;
};
