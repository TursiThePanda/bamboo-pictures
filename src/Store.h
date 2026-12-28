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

    void setRoot(const QString &path, bool on);
    void save(std::vector<Picture> &pictures); // new ones get their id
    void setCreated(const std::vector<std::pair<int, qint64>> &times); // id and time
    void setMissing(const std::vector<int> &ids, bool missing);
    void setStarred(const std::vector<int> &ids, bool starred);

    int addAlbum(const QString &name, int parent);
    void renameAlbum(int id, const QString &name);
    void deleteAlbums(const std::vector<int> &ids);
    void setInAlbum(int album, const std::vector<int> &ids, bool in);

private:
    bool run(const QString &sql);
    QSqlDatabase m_db;
    QString m_name;
};
