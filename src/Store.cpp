#include "Store.h"
#include <QDir>
#include <QSqlError>
#include <QSqlQuery>
#include <QUuid>
#include <QVariant>

Store::~Store()
{
    if (m_name.isEmpty()) return;
    m_db.close();
    m_db = QSqlDatabase();
    QSqlDatabase::removeDatabase(m_name);
}

bool Store::run(const QString &sql)
{
    QSqlQuery q(m_db);
    if (q.exec(sql)) return true;
    qWarning("index: %s", qPrintable(q.lastError().text()));
    return false;
}

bool Store::open(const QString &folder, QString *error)
{
    QDir().mkpath(folder);
    m_name = QUuid::createUuid().toString();
    m_db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), m_name);
    m_db.setDatabaseName(folder + QStringLiteral("/library.sqlite"));
    if (!m_db.open()) {
        if (error) *error = m_db.lastError().text();
        return false;
    }
    run("PRAGMA journal_mode=WAL");
    run("PRAGMA synchronous=NORMAL");
    run("PRAGMA foreign_keys=ON");
    QSqlQuery v(m_db);
    v.exec("PRAGMA user_version");
    const int version = v.next() ? v.value(0).toInt() : 0;
    v.finish();
    if (version > 1) {
        if (error) *error = QStringLiteral("The library was made by a newer Bamboo Pictures.");
        return false;
    }
    const bool ok = run("CREATE TABLE IF NOT EXISTS roots(path TEXT PRIMARY KEY)")
        && run("CREATE TABLE IF NOT EXISTS pictures(id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, camera TEXT, modified INTEGER,"
               " bytes INTEGER, width INTEGER, height INTEGER, taken INTEGER, from_file INTEGER, starred INTEGER NOT NULL DEFAULT 0,"
               " missing INTEGER NOT NULL DEFAULT 0)")
        && run("CREATE TABLE IF NOT EXISTS albums(id INTEGER PRIMARY KEY, parent INTEGER REFERENCES albums(id) ON DELETE CASCADE, name TEXT NOT NULL)")
        && run("CREATE TABLE IF NOT EXISTS album_pictures(album INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,"
               " picture INTEGER NOT NULL REFERENCES pictures(id) ON DELETE CASCADE, PRIMARY KEY(album, picture)) WITHOUT ROWID")
        && run("PRAGMA user_version=1");
    // Came later than the first tables. An older version of the program does not mind it.
    QSqlQuery c("SELECT 1 FROM pragma_table_info('pictures') WHERE name='created'", m_db);
    if (ok && !c.next()) run("ALTER TABLE pictures ADD COLUMN created INTEGER NOT NULL DEFAULT 0");
    if (!ok && error) *error = m_db.lastError().text();
    return ok;
}

std::vector<Picture> Store::pictures()
{
    std::vector<Picture> out;
    QSqlQuery q(m_db);
    q.setForwardOnly(true);
    q.exec("SELECT id, path, camera, modified, bytes, width, height, taken, from_file, starred, missing, created FROM pictures");
    while (q.next()) {
        Picture p;
        p.id = q.value(0).toInt();
        p.path = q.value(1).toString();
        p.camera = q.value(2).toString();
        p.modified = q.value(3).toLongLong();
        p.bytes = q.value(4).toLongLong();
        p.width = q.value(5).toInt();
        p.height = q.value(6).toInt();
        p.taken = q.value(7).toLongLong();
        p.takenFromFile = q.value(8).toBool();
        p.starred = q.value(9).toBool();
        p.missing = q.value(10).toBool();
        p.created = q.value(11).toLongLong();
        out.push_back(std::move(p));
    }
    return out;
}

QStringList Store::roots()
{
    QStringList out;
    QSqlQuery q("SELECT path FROM roots ORDER BY path COLLATE NOCASE", m_db);
    while (q.next()) out << q.value(0).toString();
    return out;
}

std::vector<Album> Store::albums()
{
    std::vector<Album> out;
    QSqlQuery q("SELECT id, COALESCE(parent, 0), name FROM albums ORDER BY name COLLATE NOCASE", m_db);
    while (q.next()) out.push_back({q.value(0).toInt(), q.value(1).toInt(), q.value(2).toString()});
    return out;
}

QHash<int, QSet<int>> Store::albumPictures()
{
    QHash<int, QSet<int>> out;
    QSqlQuery q("SELECT album, picture FROM album_pictures", m_db);
    while (q.next()) out[q.value(0).toInt()].insert(q.value(1).toInt());
    return out;
}

void Store::setRoot(const QString &path, bool on)
{
    QSqlQuery q(m_db);
    q.prepare(on ? "INSERT OR IGNORE INTO roots(path) VALUES(?)" : "DELETE FROM roots WHERE path=?");
    q.addBindValue(path);
    q.exec();
}

void Store::save(std::vector<Picture> &pictures)
{
    m_db.transaction();
    QSqlQuery q(m_db);
    // An existing row keeps its id, star and albums.
    q.prepare("INSERT INTO pictures(path, camera, modified, bytes, width, height, taken, from_file, created) VALUES(?,?,?,?,?,?,?,?,?)"
              " ON CONFLICT(path) DO UPDATE SET camera=excluded.camera, modified=excluded.modified, bytes=excluded.bytes,"
              " width=excluded.width, height=excluded.height, taken=excluded.taken, from_file=excluded.from_file, created=excluded.created, missing=0"
              " RETURNING id, starred");
    for (Picture &p : pictures) {
        q.bindValue(0, p.path);
        q.bindValue(1, p.camera);
        q.bindValue(2, p.modified);
        q.bindValue(3, p.bytes);
        q.bindValue(4, p.width);
        q.bindValue(5, p.height);
        q.bindValue(6, p.taken);
        q.bindValue(7, p.takenFromFile);
        q.bindValue(8, p.created);
        if (q.exec() && q.next()) {
            p.id = q.value(0).toInt();
            p.starred = q.value(1).toBool();
            p.missing = false;
        } else {
            qWarning("index: %s", qPrintable(q.lastError().text()));
        }
        q.finish();
    }
    m_db.commit();
}

static void each(QSqlDatabase &db, const char *sql, const QVariantList &front, const std::vector<int> &ids)
{
    db.transaction();
    QSqlQuery q(db);
    q.prepare(sql);
    for (int id : ids) {
        for (int i = 0; i < front.size(); ++i) q.bindValue(i, front[i]);
        q.bindValue(int(front.size()), id);
        if (!q.exec()) qWarning("index: %s", qPrintable(q.lastError().text()));
    }
    db.commit();
}

void Store::setMissing(const std::vector<int> &ids, bool on) { each(m_db, "UPDATE pictures SET missing=? WHERE id=?", {on}, ids); }
void Store::setStarred(const std::vector<int> &ids, bool on) { each(m_db, "UPDATE pictures SET starred=? WHERE id=?", {on}, ids); }
void Store::deleteAlbums(const std::vector<int> &ids) { each(m_db, "DELETE FROM albums WHERE id=?", {}, ids); }
void Store::setInAlbum(int album, const std::vector<int> &ids, bool in)
{
    each(m_db, in ? "INSERT OR IGNORE INTO album_pictures(album, picture) VALUES(?,?)" : "DELETE FROM album_pictures WHERE album=? AND picture=?", {album}, ids);
}

void Store::setCreated(const std::vector<std::pair<int, qint64>> &times)
{
    m_db.transaction();
    QSqlQuery q(m_db);
    q.prepare("UPDATE pictures SET created=? WHERE id=?");
    for (const auto &[id, time] : times) {
        q.bindValue(0, time);
        q.bindValue(1, id);
        if (!q.exec()) qWarning("index: %s", qPrintable(q.lastError().text()));
    }
    m_db.commit();
}

int Store::addAlbum(const QString &name, int parent)
{
    QSqlQuery q(m_db);
    q.prepare("INSERT INTO albums(name, parent) VALUES(?, ?)");
    q.addBindValue(name);
    q.addBindValue(parent ? QVariant(parent) : QVariant(QMetaType(QMetaType::Int)));
    if (!q.exec()) {
        qWarning("index: %s", qPrintable(q.lastError().text()));
        return 0;
    }
    return q.lastInsertId().toInt();
}

void Store::renameAlbum(int id, const QString &name)
{
    QSqlQuery q(m_db);
    q.prepare("UPDATE albums SET name=? WHERE id=?");
    q.addBindValue(name);
    q.addBindValue(id);
    q.exec();
}
