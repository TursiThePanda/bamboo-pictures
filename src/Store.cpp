#include "Store.h"
#include <algorithm>
#include <QDir>
#include <QJsonDocument>
#include <QJsonObject>
#include <QFileInfo>
#include <QSqlError>
#include <QSqlQuery>
#include <QUuid>
#include <QVariant>
#include <utility>

Store::~Store()
{
    if (m_name.isEmpty()) return;
    m_db.close();
    m_db = QSqlDatabase();
    QSqlDatabase::removeDatabase(m_name);
}

bool Store::run(const QString &sql, const QVariantList &values)
{
    QSqlQuery q(m_db);
    q.prepare(sql);
    for (const QVariant &v : values) q.addBindValue(v);
    return q.exec() || fail(q.lastError());
}

bool Store::fail(const QSqlError &e)
{
    m_error = e.text().trimmed();
    if (m_error.isEmpty()) m_error = QStringLiteral("unknown error");
    qWarning("index: %s", qPrintable(m_error));
    return false;
}

// All of it or nothing.
bool Store::change(const std::function<bool()> &work)
{
    if (!m_db.transaction()) return fail(m_db.lastError());
    if (work() && (m_db.commit() || fail(m_db.lastError()))) return true;
    m_db.rollback();
    return false;
}

QString Store::takeError() { return std::exchange(m_error, QString()); }

// A store that cannot be used is closed again, so that nothing is written into a damaged or newer one.
bool Store::open(const QString &folder, QString *error)
{
    m_error.clear();
    if (prepare(folder)) { m_error.clear(); return true; }
    if (error) *error = m_error.isEmpty() ? QStringLiteral("unknown error") : m_error;
    m_error.clear();
    m_db.close();
    return false;
}

bool Store::prepare(const QString &folder)
{
    QDir().mkpath(folder);
    m_made = !QFileInfo::exists(folder + QStringLiteral("/library.sqlite"));
    m_name = QUuid::createUuid().toString();
    m_db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"), m_name);
    m_db.setDatabaseName(folder + QStringLiteral("/library.sqlite"));
    if (!m_db.open()) return fail(m_db.lastError());
    run("PRAGMA journal_mode=WAL");
    run("PRAGMA synchronous=NORMAL");
    run("PRAGMA foreign_keys=ON");
    QSqlQuery v(m_db);
    if (!v.exec("PRAGMA user_version")) return fail(v.lastError());
    const int version = v.next() ? v.value(0).toInt() : 0;
    v.finish();
    if (version > 1) {
        m_error = QStringLiteral("The library was made by a newer Bamboo Pictures.");
        return false;
    }
    const bool ok = run("CREATE TABLE IF NOT EXISTS roots(path TEXT PRIMARY KEY)")
        && run("CREATE TABLE IF NOT EXISTS pictures(id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, camera TEXT, modified INTEGER,"
               " bytes INTEGER, width INTEGER, height INTEGER, taken INTEGER, from_file INTEGER, starred INTEGER NOT NULL DEFAULT 0,"
               " missing INTEGER NOT NULL DEFAULT 0)")
        && run("CREATE TABLE IF NOT EXISTS albums(id INTEGER PRIMARY KEY, parent INTEGER REFERENCES albums(id) ON DELETE CASCADE, name TEXT NOT NULL)")
        && run("CREATE TABLE IF NOT EXISTS album_pictures(album INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,"
               " picture INTEGER NOT NULL REFERENCES pictures(id) ON DELETE CASCADE, PRIMARY KEY(album, picture)) WITHOUT ROWID")
        && (version == 1 || run("PRAGMA user_version=1"));
    // Came later than the first tables. An older version of the program does not mind it.
    QSqlQuery c("SELECT 1 FROM pragma_table_info('pictures') WHERE name='created'", m_db);
    if (ok && !c.next()) run("ALTER TABLE pictures ADD COLUMN created INTEGER NOT NULL DEFAULT 0");
    QSet<QString> columns;
    for (QSqlQuery a("SELECT name FROM pragma_table_info('albums')", m_db); a.next();) columns << a.value(0).toString();
    for (const auto &[name, type] : {std::pair("cover", "INTEGER NOT NULL DEFAULT 0"), {"starred", "INTEGER NOT NULL DEFAULT 0"}, {"own_order", "INTEGER NOT NULL DEFAULT 0"}, {"rule", "TEXT"}})
        if (ok && !columns.contains(QLatin1String(name))) run(QStringLiteral("ALTER TABLE albums ADD COLUMN %1 %2").arg(QLatin1String(name), QLatin1String(type)));
    // The order also holds pictures of the albums inside and of smart albums, so it is not a part of album_pictures.
    if (ok) run("CREATE TABLE IF NOT EXISTS album_order(album INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE,"
                " picture INTEGER NOT NULL REFERENCES pictures(id) ON DELETE CASCADE, pos INTEGER NOT NULL, PRIMARY KEY(album, picture)) WITHOUT ROWID");
    // The number of a deleted album is never given to another one: a rule or the start of the program may still name it.
    return ok && run("CREATE TABLE IF NOT EXISTS starred_folders(path TEXT PRIMARY KEY)") && run("CREATE TABLE IF NOT EXISTS last_ids(name TEXT PRIMARY KEY, id INTEGER NOT NULL)")
        && run("CREATE TABLE IF NOT EXISTS moves(old TEXT PRIMARY KEY, new TEXT NOT NULL)")
        && run("CREATE TABLE IF NOT EXISTS sums(picture INTEGER PRIMARY KEY REFERENCES pictures(id) ON DELETE CASCADE, bytes INTEGER NOT NULL, modified INTEGER NOT NULL, head TEXT NOT NULL, whole TEXT)")
        && run("CREATE TABLE IF NOT EXISTS copy_choices(sum TEXT PRIMARY KEY, keep INTEGER NOT NULL)");
}

std::vector<Picture> Store::pictures()
{
    std::vector<Picture> out;
    QSqlQuery q(m_db);
    q.setForwardOnly(true);
    if (!q.exec("SELECT id, path, camera, modified, bytes, width, height, taken, from_file, starred, missing, created FROM pictures")) fail(q.lastError());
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
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

QStringList Store::roots()
{
    QStringList out;
    QSqlQuery q("SELECT path FROM roots ORDER BY path COLLATE NOCASE", m_db);
    while (q.next()) out << q.value(0).toString();
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

std::vector<Album> Store::albums()
{
    std::vector<Album> out;
    QSqlQuery q("SELECT id, COALESCE(parent, 0), name, cover, starred, own_order, rule FROM albums ORDER BY name COLLATE NOCASE", m_db);
    while (q.next()) {
        Album a{q.value(0).toInt(), q.value(1).toInt(), q.value(2).toString(), q.value(3).toInt(), q.value(4).toBool(), q.value(5).toBool(), {}};
        if (const QByteArray rule = q.value(6).toByteArray(); !rule.isEmpty()) {
            const QJsonObject o = QJsonDocument::fromJson(rule).object();
            // A rule of a newer version that cannot be read finds nothing, but the album stays a smart one.
            a.rule = o.isEmpty() ? QVariantMap{{"within", "unknown"}} : o.toVariantMap();
        }
        out.push_back(std::move(a));
    }
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

QHash<int, QSet<int>> Store::albumPictures()
{
    QHash<int, QSet<int>> out;
    QSqlQuery q("SELECT album, picture FROM album_pictures", m_db);
    while (q.next()) out[q.value(0).toInt()].insert(q.value(1).toInt());
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

std::vector<int> Store::order(int album)
{
    std::vector<int> out;
    QSqlQuery q(m_db);
    q.prepare("SELECT picture FROM album_order WHERE album=? ORDER BY pos");
    q.addBindValue(album);
    q.exec();
    while (q.next()) out.push_back(q.value(0).toInt());
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

QSet<QString> Store::starredFolders()
{
    QSet<QString> out;
    QSqlQuery q("SELECT path FROM starred_folders", m_db);
    while (q.next()) out << q.value(0).toString();
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

bool Store::setRule(int album, const QVariantMap &rule) { return run("UPDATE albums SET rule=? WHERE id=?", {QString::fromUtf8(QJsonDocument(QJsonObject::fromVariantMap(rule)).toJson(QJsonDocument::Compact)), album}); }
bool Store::setCover(int album, int picture) { return run("UPDATE albums SET cover=? WHERE id=?", {picture, album}); }
bool Store::setAlbumStarred(int album, bool on) { return run("UPDATE albums SET starred=? WHERE id=?", {int(on), album}); }
bool Store::setFolderStarred(const QString &path, bool on) { return run(on ? "INSERT OR IGNORE INTO starred_folders(path) VALUES(?)" : "DELETE FROM starred_folders WHERE path=?", {path}); }
bool Store::setOwnOrder(int album, bool on) { return run("UPDATE albums SET own_order=? WHERE id=?", {int(on), album}); }
bool Store::setRoot(const QString &path, bool on) { return run(on ? "INSERT OR IGNORE INTO roots(path) VALUES(?)" : "DELETE FROM roots WHERE path=?", {path}); }
bool Store::renameAlbum(int id, const QString &name) { return run("UPDATE albums SET name=? WHERE id=?", {name, id}); }

bool Store::startMove(const QString &from, const QString &to) { return run("INSERT OR REPLACE INTO moves(old, new) VALUES(?, ?)", {from, to}); }
bool Store::forgetMove(const QString &from) { return run("DELETE FROM moves WHERE old=?", {from}); }
std::vector<std::pair<QString, QString>> Store::openMoves()
{
    std::vector<std::pair<QString, QString>> out;
    QSqlQuery q("SELECT old, new FROM moves", m_db);
    while (q.next()) out.emplace_back(q.value(0).toString(), q.value(1).toString());
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

bool Store::clearTwins() { return run("CREATE TEMP TABLE IF NOT EXISTS twins(mine INTEGER, other INTEGER)") && run("DELETE FROM twins"); }

// What the other row was given goes to mine, and the other one goes.
bool Store::joinTwins()
{
    return run("UPDATE pictures SET starred=1 WHERE id IN (SELECT t.mine FROM twins t JOIN pictures o ON o.id = t.other WHERE o.starred)")
        && run("INSERT OR IGNORE INTO album_pictures(album, picture) SELECT a.album, t.mine FROM album_pictures a JOIN twins t ON t.other = a.picture")
        && run("INSERT OR IGNORE INTO album_order(album, picture, pos) SELECT a.album, t.mine, a.pos FROM album_order a JOIN twins t ON t.other = a.picture")
        && run("UPDATE albums SET cover = (SELECT mine FROM twins WHERE other = cover) WHERE cover IN (SELECT other FROM twins)")
        && run("DELETE FROM pictures WHERE id IN (SELECT other FROM twins)");
}

bool Store::movePictures(const std::vector<std::pair<int, Picture>> &moved)
{
    QList<QVariantList> twins, paths;
    for (const auto &[id, p] : moved) {
        twins << QVariantList{id, p.id};
        paths << QVariantList{p.path, p.created, id};
    }
    return change([&] { return clearTwins() && each("INSERT INTO twins(mine, other) VALUES(?, ?)", twins) && joinTwins() && each("UPDATE pictures SET path=?, created=?, missing=0 WHERE id=?", paths); });
}

bool Store::moveFolder(const QString &from, const QString &to)
{
    const auto open = [](const QString &p) { return p.endsWith(u'/') ? p : p + u'/'; }; // a whole disk is "E:/"
    const QString in = open(from), out = open(to);
    return change([&] {
        // Rows that are left at the new place, as when the folder had that name before: they are the same pictures.
        bool ok = clearTwins()
            && run("INSERT INTO twins SELECT p.id, o.id FROM pictures p JOIN pictures o ON o.path = ? || substr(p.path, length(?) + 1) WHERE substr(p.path, 1, length(?)) = ?", {out, in, in, in})
            && joinTwins()
            && run("UPDATE pictures SET path = ? || substr(path, length(?) + 1) WHERE substr(path, 1, length(?)) = ?", {out, in, in, in});
        for (const char *table : {"roots", "starred_folders"}) {
            const QString sql = QStringLiteral("UPDATE OR REPLACE %1 SET path = ").arg(QLatin1StringView(table));
            ok = ok && run(sql + "? WHERE path = ?", {to, from}) && run(sql + "? || substr(path, length(?) + 1) WHERE substr(path, 1, length(?)) = ?", {out, in, in, in});
        }
        for (const Album &a : ok ? albums() : std::vector<Album>()) {
            if (!a.rule) continue;
            const QString within = a.rule->value("within").toString(), folder = within.mid(7);
            if (!within.startsWith(u"folder:") || (folder != from && !folder.startsWith(in))) continue;
            QVariantMap rule = *a.rule;
            rule["within"] = QString(u"folder:" + (folder == from ? to : out + folder.mid(in.size())));
            ok = ok && setRule(a.id, rule);
        }
        return ok && forgetMove(from);
    });
}

bool Store::each(const QString &sql, const QList<QVariantList> &rows)
{
    QSqlQuery q(m_db);
    if (!q.prepare(sql)) return fail(q.lastError());
    for (const QVariantList &row : rows) {
        for (int i = 0; i < row.size(); ++i) q.bindValue(i, row[i]);
        if (!q.exec()) return fail(q.lastError());
    }
    return true;
}

bool Store::setOrder(int album, const std::vector<int> &pictures)
{
    QList<QVariantList> rows;
    for (int i = 0; i < int(pictures.size()); ++i) rows << QVariantList{album, pictures[i], i};
    return change([&] {
        return run("DELETE FROM album_order WHERE album=?", {album}) && each("INSERT INTO album_order(album, picture, pos) VALUES(?,?,?)", rows)
            && run("UPDATE albums SET own_order=1 WHERE id=?", {album});
    });
}

bool Store::save(std::vector<Picture> &pictures)
{
    const bool ok = change([&] {
        QSqlQuery q(m_db);
        // An existing row keeps its id, star and albums.
        if (!q.prepare("INSERT INTO pictures(path, camera, modified, bytes, width, height, taken, from_file, created) VALUES(?,?,?,?,?,?,?,?,?)"
                       " ON CONFLICT(path) DO UPDATE SET camera=excluded.camera, modified=excluded.modified, bytes=excluded.bytes,"
                       " width=excluded.width, height=excluded.height, taken=excluded.taken, from_file=excluded.from_file, created=excluded.created, missing=0"
                       " RETURNING id, starred")) return fail(q.lastError());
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
            if (!q.exec() || !q.next()) return fail(q.lastError());
            p.id = q.value(0).toInt();
            p.starred = q.value(1).toBool();
            p.missing = false;
            q.finish();
        }
        return true;
    });
    if (!ok) for (Picture &p : pictures) p.id = 0;
    return ok;
}

static QList<QVariantList> rowsOf(const QVariantList &front, const std::vector<int> &ids)
{
    QList<QVariantList> out;
    for (int id : ids) out << front + QVariantList{id};
    return out;
}

bool Store::setMissing(const std::vector<int> &ids, bool on) { return change([&] { return each("UPDATE pictures SET missing=? WHERE id=?", rowsOf({on}, ids)); }); }
bool Store::setStarred(const std::vector<int> &ids, bool on) { return change([&] { return each("UPDATE pictures SET starred=? WHERE id=?", rowsOf({on}, ids)); }); }
bool Store::deleteAlbums(const std::vector<int> &ids) { return change([&] { 
    return run("INSERT OR REPLACE INTO last_ids(name, id) SELECT 'albums', MAX(COALESCE((SELECT MAX(id) FROM albums), 0), COALESCE((SELECT id FROM last_ids WHERE name='albums'), 0))")
        && each("DELETE FROM albums WHERE id=?", rowsOf({}, ids)); }); }
bool Store::setInAlbums(const std::vector<int> &albums, const std::vector<int> &ids, bool in)
{
    return change([&] {
        return std::all_of(albums.begin(), albums.end(), [&](int a) {
            return each(in ? "INSERT OR IGNORE INTO album_pictures(album, picture) VALUES(?,?)" : "DELETE FROM album_pictures WHERE album=? AND picture=?", rowsOf({a}, ids));
        });
    });
}

bool Store::setCreated(const std::vector<std::pair<int, qint64>> &times)
{
    QList<QVariantList> rows;
    for (const auto &[id, time] : times) rows << QVariantList{time, id};
    return change([&] { return each("UPDATE pictures SET created=? WHERE id=?", rows); });
}

int Store::addAlbum(const QString &name, int parent, const QVariantMap *rule)
{
    int id = 0;
    const bool ok = change([&] {
        QSqlQuery q(m_db);
        if (!q.exec("SELECT 1 + MAX(COALESCE((SELECT MAX(id) FROM albums), 0), COALESCE((SELECT id FROM last_ids WHERE name='albums'), 0))") || !q.next()) return fail(q.lastError());
        id = q.value(0).toInt();
        q.finish();
        return run("INSERT INTO albums(id, name, parent) VALUES(?, ?, ?)", {id, name, parent ? QVariant(parent) : QVariant(QMetaType(QMetaType::Int))})
            && run("INSERT OR REPLACE INTO last_ids(name, id) VALUES('albums', ?)", {id}) && (!rule || setRule(id, *rule));
    });
    return ok ? id : 0;
}

// ---- copies

QHash<int, Sum> Store::sums()
{
    QHash<int, Sum> out;
    QSqlQuery q("SELECT picture, bytes, modified, head, whole FROM sums", m_db);
    while (q.next()) out.insert(q.value(0).toInt(), Sum{q.value(3).toString().toLatin1(), q.value(4).toString().toLatin1(), q.value(1).toLongLong(), q.value(2).toLongLong()});
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

bool Store::setSums(const std::vector<std::pair<int, Sum>> &sums)
{
    QList<QVariantList> known, unknown;
    for (const auto &[id, s] : sums) {
        if (s.head.isEmpty()) unknown << QVariantList{id};
        else known << QVariantList{id, s.bytes, s.modified, QString::fromLatin1(s.head), QString::fromLatin1(s.whole)};
    }
    return change([&] { return each("DELETE FROM sums WHERE picture=?", unknown) && each("INSERT OR REPLACE INTO sums(picture, bytes, modified, head, whole) VALUES(?,?,?,?,?)", known); });
}

QHash<QByteArray, QList<int>> Store::choices()
{
    QHash<QByteArray, QList<int>> out;
    QSqlQuery q("SELECT sum, keep FROM copy_choices", m_db);
    while (q.next()) for (const QString &id : q.value(1).toString().split(u',')) out[q.value(0).toString().toLatin1()] << id.toInt();
    if (q.lastError().isValid()) fail(q.lastError());
    return out;
}

// More of them are written with commas. A version that knows only one reads that as 0 and proposes nothing, which harms nobody.
bool Store::setChoice(const QByteArray &sum, const QList<int> &keep)
{
    QStringList ids;
    for (int id : keep) ids << QString::number(id);
    return run("INSERT OR REPLACE INTO copy_choices(sum, keep) VALUES(?, ?)", {QString::fromLatin1(sum), ids.join(u',')});
}

bool Store::give(const std::vector<Given> &gifts, bool back)
{
    QList<QVariantList> stars, in, places, covers;
    for (const Given &g : gifts) {
        if (g.star) stars << QVariantList{int(!back), g.to};
        for (int a : g.albums) { in << QVariantList{a, g.to}; places << QVariantList{g.to, a, g.from}; }
        for (int a : g.covers) covers << QVariantList{back ? g.from : g.to, a};
    }
    return change([&] {
        return each("UPDATE pictures SET starred=? WHERE id=?", stars) && each("UPDATE albums SET cover=? WHERE id=?", covers)
            && (back ? each("DELETE FROM album_pictures WHERE album=? AND picture=?", in) && each("DELETE FROM album_order WHERE album=? AND picture=?", in)
                     : each("INSERT OR IGNORE INTO album_pictures(album, picture) VALUES(?,?)", in)
                       && each("INSERT OR IGNORE INTO album_order(album, picture, pos) SELECT album, ?, pos FROM album_order WHERE album=? AND picture=?", places));
    });
}
