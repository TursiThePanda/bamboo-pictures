import Foundation
import SQLite3

/// The index in library.sqlite. The same tables as the version for Windows and Linux (../src/Store.cpp).
@MainActor
final class Store {
    struct Failure: Error, CustomStringConvertible { let description: String }
    private nonisolated(unsafe) var db: OpaquePointer?

    /// There was no library in the folder.
    let made: Bool

    init(folder: URL) throws {
        made = !FileManager.default.fileExists(atPath: folder.appendingPathComponent("library.sqlite").path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard sqlite3_open(folder.appendingPathComponent("library.sqlite").path, &db) == SQLITE_OK else { throw failure() }
        sqlite3_busy_timeout(db, 3000)
        try run("PRAGMA journal_mode=WAL")
        try run("PRAGMA synchronous=NORMAL")
        try run("PRAGMA foreign_keys=ON")
        var version = 0
        try rows("PRAGMA user_version") { version = $0.int(0) }
        if version > 1 { throw Failure(description: tr("The library was made by a newer Bamboo Pictures.")) }
        for sql in [
            "CREATE TABLE IF NOT EXISTS roots(path TEXT PRIMARY KEY)",
            "CREATE TABLE IF NOT EXISTS pictures(id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, camera TEXT, modified INTEGER, bytes INTEGER, width INTEGER, height INTEGER, taken INTEGER, from_file INTEGER, starred INTEGER NOT NULL DEFAULT 0, missing INTEGER NOT NULL DEFAULT 0)",
            "CREATE TABLE IF NOT EXISTS albums(id INTEGER PRIMARY KEY, parent INTEGER REFERENCES albums(id) ON DELETE CASCADE, name TEXT NOT NULL)",
            "CREATE TABLE IF NOT EXISTS album_pictures(album INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE, picture INTEGER NOT NULL REFERENCES pictures(id) ON DELETE CASCADE, PRIMARY KEY(album, picture)) WITHOUT ROWID",
        ] { try run(sql) }
        if version != 1 { try run("PRAGMA user_version=1") }
        // Came later than the first tables. An older version of the app does not mind it.
        var there = false
        try rows("SELECT 1 FROM pragma_table_info('pictures') WHERE name='created'") { _ in there = true }
        if !there { try run("ALTER TABLE pictures ADD COLUMN created INTEGER NOT NULL DEFAULT 0") }
        there = false
        try rows("SELECT 1 FROM pragma_table_info('pictures') WHERE name='edited'") { _ in there = true }
        if !there { try run("ALTER TABLE pictures ADD COLUMN edited INTEGER NOT NULL DEFAULT 0") }
        there = false
        try rows("SELECT 1 FROM pragma_table_info('pictures') WHERE name='length'") { _ in there = true }
        if !there { try run("ALTER TABLE pictures ADD COLUMN length INTEGER NOT NULL DEFAULT 0") }
        var columns: Set<String> = []
        try rows("SELECT name FROM pragma_table_info('albums')") { columns.insert($0.text(0)) }
        for (name, type) in [("cover", "INTEGER NOT NULL DEFAULT 0"), ("starred", "INTEGER NOT NULL DEFAULT 0"), ("own_order", "INTEGER NOT NULL DEFAULT 0"), ("rule", "TEXT")] where !columns.contains(name) {
            try run("ALTER TABLE albums ADD COLUMN \(name) \(type)")
        }
        // The order also holds pictures of the albums inside and of smart albums, so it is not a part of album_pictures.
        try run("CREATE TABLE IF NOT EXISTS album_order(album INTEGER NOT NULL REFERENCES albums(id) ON DELETE CASCADE, picture INTEGER NOT NULL REFERENCES pictures(id) ON DELETE CASCADE, pos INTEGER NOT NULL, PRIMARY KEY(album, picture)) WITHOUT ROWID")
        try run("CREATE TABLE IF NOT EXISTS starred_folders(path TEXT PRIMARY KEY)")
        // The number of a deleted album is never given to another one: a rule or the start of the app may still name it.
        try run("CREATE TABLE IF NOT EXISTS last_ids(name TEXT PRIMARY KEY, id INTEGER NOT NULL)")
        try run("CREATE TABLE IF NOT EXISTS moves(old TEXT PRIMARY KEY, new TEXT NOT NULL)")
        try run("CREATE TABLE IF NOT EXISTS sums(picture INTEGER PRIMARY KEY REFERENCES pictures(id) ON DELETE CASCADE, bytes INTEGER NOT NULL, modified INTEGER NOT NULL, head TEXT NOT NULL, whole TEXT)")
        // Where pictures were taken; a row without a place was looked at and has none.
        try run("CREATE TABLE IF NOT EXISTS places(picture INTEGER PRIMARY KEY REFERENCES pictures(id) ON DELETE CASCADE, bytes INTEGER NOT NULL, modified INTEGER NOT NULL, latitude REAL, longitude REAL)")
        try run("CREATE TABLE IF NOT EXISTS copy_choices(sum TEXT PRIMARY KEY, keep INTEGER NOT NULL)")
        try run("CREATE TABLE IF NOT EXISTS imports(whole TEXT PRIMARY KEY, name TEXT NOT NULL, bytes INTEGER NOT NULL, modified INTEGER NOT NULL, head TEXT NOT NULL, place TEXT NOT NULL, health TEXT NOT NULL, at INTEGER NOT NULL) WITHOUT ROWID")
    }

    deinit { sqlite3_close_v2(db) }

    // MARK: Imports

    /// What came from cards and disks. The key is the sum of the original.
    func imports() throws -> [Import.Past] {
        var out: [Import.Past] = []
        try rows("SELECT name, bytes, modified, head, whole, place, health, at FROM imports") {
            out.append(.init(name: $0.text(0), bytes: $0.int(1), modified: $0.int(2), head: $0.text(3), whole: $0.text(4), place: $0.text(5), health: Health(rawValue: $0.text(6)) ?? .unknown, when: $0.int(7)))
        }
        return out
    }
    func addImports(_ all: [Import.Past]) throws {
        guard !all.isEmpty else { return }
        try many("INSERT OR REPLACE INTO imports(whole, name, bytes, modified, head, place, health, at) VALUES(?,?,?,?,?,?,?,?)") { s in
            for p in all { try step(s, [.text(p.whole), .text(p.name), .int(p.bytes), .int(p.modified), .text(p.head), .text(p.place), .text(p.health.rawValue), .int(p.when)]) }
        }
    }

    // MARK: SQLite

    enum Value { case int(Int), text(String), real(Double), null }
    struct Row {
        let statement: OpaquePointer
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
        func real(_ i: Int32) -> Double? { sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : sqlite3_column_double(statement, i) }
        func text(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
    }

    private func failure() -> Failure { Failure(description: db.map { String(cString: sqlite3_errmsg($0)) } ?? tr("The library cannot be opened")) }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { throw failure() }
        return s
    }

    private func step(_ s: OpaquePointer, _ values: [Value], _ each: (Row) -> Void = { _ in }) throws {
        defer { sqlite3_reset(s) }
        for (i, v) in values.enumerated() {
            switch v {
            case .int(let n): sqlite3_bind_int64(s, Int32(i + 1), Int64(n))
            case .text(let t): sqlite3_bind_text(s, Int32(i + 1), t, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .real(let v): sqlite3_bind_double(s, Int32(i + 1), v)
            case .null: sqlite3_bind_null(s, Int32(i + 1))
            }
        }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: each(Row(statement: s))
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func rows(_ sql: String, _ values: [Value] = [], _ each: (Row) -> Void) throws {
        let s = try prepare(sql)
        defer { sqlite3_finalize(s) }
        try step(s, values, each)
    }

    private func run(_ sql: String, _ values: [Value] = []) throws { try rows(sql, values) { _ in } }

    /// All or nothing.
    private func many(_ sql: String, _ work: (OpaquePointer) throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            let s = try prepare(sql)
            defer { sqlite3_finalize(s) }
            try work(s)
            try run("COMMIT")
        } catch { try? run("ROLLBACK"); throw error }
    }

    // MARK: Reading

    func pictures() throws -> [Picture] {
        var out: [Picture] = []
        try rows("SELECT id, path, camera, modified, bytes, width, height, taken, from_file, starred, missing, created, edited, length FROM pictures") {
            out.append(Picture(id: $0.int(0), path: $0.text(1), camera: $0.text(2), modified: $0.int(3), created: $0.int(11), bytes: $0.int(4), width: $0.int(5), height: $0.int(6),
                               taken: $0.int(7), takenFromFile: $0.int(8) != 0, length: $0.int(13), edited: $0.int(12), starred: $0.int(9) != 0, missing: $0.int(10) != 0))
        }
        return out
    }
    func roots() throws -> [String] {
        var out: [String] = []
        try rows("SELECT path FROM roots ORDER BY path COLLATE NOCASE") { out.append($0.text(0)) }
        return out
    }
    func albums() throws -> [Album] {
        var out: [Album] = []
        try rows("SELECT id, COALESCE(parent, 0), name, cover, starred, own_order, rule FROM albums") {
            let rule = $0.text(6)
            // A rule of a newer version that cannot be read finds nothing, but the album stays a smart one.
            out.append(Album(id: $0.int(0), parent: $0.int(1), name: $0.text(2), cover: $0.int(3), starred: $0.int(4) != 0, ownOrder: $0.int(5) != 0,
                             rule: rule.isEmpty ? nil : (try? JSONDecoder().decode(Rule.self, from: Data(rule.utf8))) ?? Rule(within: "unknown")))
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func albumPictures() throws -> [Int: Set<Int>] {
        var out: [Int: Set<Int>] = [:]
        try rows("SELECT album, picture FROM album_pictures") { out[$0.int(0), default: []].insert($0.int(1)) }
        return out
    }

    func order(of album: Int) throws -> [Int] {
        var out: [Int] = []
        try rows("SELECT picture FROM album_order WHERE album=? ORDER BY pos", [.int(album)]) { out.append($0.int(0)) }
        return out
    }
    func starredFolders() throws -> Set<String> {
        var out: Set<String> = []
        try rows("SELECT path FROM starred_folders") { out.insert($0.text(0)) }
        return out
    }

    // MARK: Writing

    func setRoot(_ path: String, _ on: Bool) throws { try run(on ? "INSERT OR IGNORE INTO roots(path) VALUES(?)" : "DELETE FROM roots WHERE path=?", [.text(path)]) }

    /// An existing row keeps its id, star and albums. Fills them into `pictures`.
    func save(_ pictures: inout [Picture]) throws {
        var done = pictures
        try many("INSERT INTO pictures(path, camera, modified, bytes, width, height, taken, from_file, created, edited, length) VALUES(?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET camera=excluded.camera, modified=excluded.modified, bytes=excluded.bytes, width=excluded.width, height=excluded.height, taken=excluded.taken, from_file=excluded.from_file, created=excluded.created, edited=excluded.edited, length=excluded.length, missing=0 RETURNING id, starred") { s in
            for i in done.indices {
                let p = done[i]
                try step(s, [.text(p.path), .text(p.camera), .int(p.modified), .int(p.bytes), .int(p.width), .int(p.height), .int(p.taken), .int(p.takenFromFile ? 1 : 0), .int(p.created), .int(p.edited), .int(p.length)]) {
                    done[i].id = $0.int(0)
                    done[i].starred = $0.int(1) != 0
                    done[i].missing = false
                }
            }
        }
        pictures = done
    }

    // MARK: Folders and pictures under another path

    /// A folder that is being renamed on the disk is written down first, so that the app can end in the middle of it.
    func startMove(_ from: String, _ to: String) throws { try run("INSERT OR REPLACE INTO moves(old, new) VALUES(?, ?)", [.text(from), .text(to)]) }
    func forgetMove(_ from: String) throws { try run("DELETE FROM moves WHERE old=?", [.text(from)]) }
    func openMoves() throws -> [(String, String)] {
        var out: [(String, String)] = []
        try rows("SELECT old, new FROM moves") { out.append(($0.text(0), $0.text(1))) }
        return out
    }

    private func change(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try work(); try run("COMMIT") } catch { try? run("ROLLBACK"); throw error }
    }
    private func clearTwins() throws { try run("CREATE TEMP TABLE IF NOT EXISTS twins(mine INTEGER, other INTEGER)"); try run("DELETE FROM twins") }
    /// What the other row was given goes to mine, and the other one goes.
    private func joinTwins() throws {
        for sql in [
            "UPDATE pictures SET starred=1 WHERE id IN (SELECT t.mine FROM twins t JOIN pictures o ON o.id = t.other WHERE o.starred)",
            "INSERT OR IGNORE INTO album_pictures(album, picture) SELECT a.album, t.mine FROM album_pictures a JOIN twins t ON t.other = a.picture",
            "INSERT OR IGNORE INTO album_order(album, picture, pos) SELECT a.album, t.mine, a.pos FROM album_order a JOIN twins t ON t.other = a.picture",
            "UPDATE albums SET cover = (SELECT mine FROM twins WHERE other = cover) WHERE cover IN (SELECT other FROM twins)",
            "DELETE FROM pictures WHERE id IN (SELECT other FROM twins)",
        ] { try run(sql) }
    }
    /// Everything that knows the folder or something in it by its path. Ids stay, and with them stars, albums and covers.
    func moveFolder(_ from: String, _ to: String) throws {
        let inside = Value.text(from + "/"), out = Value.text(to + "/")
        try change {
            // Rows that are left at the new place, as when the folder had that name before: they are the same pictures.
            try clearTwins()
            try run("INSERT INTO twins SELECT p.id, o.id FROM pictures p JOIN pictures o ON o.path = ? || substr(p.path, length(?) + 1) WHERE substr(p.path, 1, length(?)) = ?", [out, inside, inside, inside])
            try joinTwins()
            try run("UPDATE pictures SET path = ? || substr(path, length(?) + 1) WHERE substr(path, 1, length(?)) = ?", [out, inside, inside, inside])
            for table in ["roots", "starred_folders"] {
                try run("UPDATE OR REPLACE \(table) SET path = ? WHERE path = ?", [.text(to), .text(from)])
                try run("UPDATE OR REPLACE \(table) SET path = ? || substr(path, length(?) + 1) WHERE substr(path, 1, length(?)) = ?", [out, inside, inside, inside])
            }
            for a in try albums() {
                guard var rule = a.rule, rule.within.hasPrefix("folder:") else { continue }
                let folder = String(rule.within.dropFirst(7))
                guard folder == from || folder.hasPrefix(from + "/") else { continue }
                rule.within = "folder:" + to + folder.dropFirst(from.count)
                try setRule(a.id, rule)
            }
            try forgetMove(from)
        }
    }
    /// Pictures found again under another path: the id they had, and the row that a scan made for the new path.
    func movePictures(_ moved: [(id: Int, now: Picture)]) throws {
        try change {
            try clearTwins()
            for m in moved { try run("INSERT INTO twins(mine, other) VALUES(?, ?)", [.int(m.id), .int(m.now.id)]) }
            try joinTwins()
            for m in moved { try run("UPDATE pictures SET path=?, created=?, missing=0 WHERE id=?", [.text(m.now.path), .int(m.now.created), .int(m.id)]) }
        }
    }

    // MARK: Copies

    func spots() throws -> [Int: Spot] {
        var out: [Int: Spot] = [:]
        try rows("SELECT picture, bytes, modified, latitude, longitude FROM places") {
            let a = $0.real(3), b = $0.real(4)
            out[$0.int(0)] = Spot(latitude: a ?? 0, longitude: b ?? 0, known: a != nil && b != nil, bytes: $0.int(1), modified: $0.int(2))
        }
        return out
    }
    func setSpots(_ all: [Int: Spot]) throws {
        try many("INSERT OR REPLACE INTO places(picture, bytes, modified, latitude, longitude) VALUES(?,?,?,?,?)") { s in
            for (id, p) in all { try step(s, [.int(id), .int(p.bytes), .int(p.modified), p.known ? .real(p.latitude) : .null, p.known ? .real(p.longitude) : .null]) }
        }
    }
    func sums() throws -> [Int: Sum] {
        var out: [Int: Sum] = [:]
        try rows("SELECT picture, bytes, modified, head, whole FROM sums") { out[$0.int(0)] = Sum(head: $0.text(3), whole: $0.text(4), bytes: $0.int(1), modified: $0.int(2)) }
        return out
    }
    /// One without a head is forgotten.
    func setSums(_ sums: [Int: Sum]) throws {
        try change {
            for (id, s) in sums {
                if s.head.isEmpty { try run("DELETE FROM sums WHERE picture=?", [.int(id)]) }
                else { try run("INSERT OR REPLACE INTO sums(picture, bytes, modified, head, whole) VALUES(?,?,?,?,?)", [.int(id), .int(s.bytes), .int(s.modified), .text(s.head), .text(s.whole)]) }
            }
        }
    }
    /// Which of the same files stay, by their sum; 0 = all of them.
    func choices() throws -> [String: [Int]] {
        var out: [String: [Int]] = [:]
        try rows("SELECT sum, keep FROM copy_choices") { out[$0.text(0)] = $0.text(1).split(separator: ",").compactMap { Int($0) } }
        return out
    }
    /// More of them are written with commas. A version that knows only one reads less and proposes, but asks before anything goes.
    func setChoice(_ sum: String, _ keep: [Int]) throws { try run("INSERT OR REPLACE INTO copy_choices(sum, keep) VALUES(?, ?)", [.text(sum), .text(keep.map(String.init).joined(separator: ","))]) }

    /// What a picture got from its copy that went to the Trash.
    struct Given: Sendable { var from: Int, to: Int, star = false, albums: [Int] = [], covers: [Int] = [] }     // albums it came into, and those whose cover it is now
    func give(_ gifts: [Given], back: Bool) throws {
        try change {
            for g in gifts {
                if g.star { try run("UPDATE pictures SET starred=? WHERE id=?", [.int(back ? 0 : 1), .int(g.to)]) }
                for a in g.covers { try run("UPDATE albums SET cover=? WHERE id=?", [.int(back ? g.from : g.to), .int(a)]) }
                for a in g.albums {
                    if back {
                        for table in ["album_pictures", "album_order"] { try run("DELETE FROM \(table) WHERE album=? AND picture=?", [.int(a), .int(g.to)]) }
                    } else {
                        try run("INSERT OR IGNORE INTO album_pictures(album, picture) VALUES(?,?)", [.int(a), .int(g.to)])
                        try run("INSERT OR IGNORE INTO album_order(album, picture, pos) SELECT album, ?, pos FROM album_order WHERE album=? AND picture=?", [.int(g.to), .int(a), .int(g.from)])
                    }
                }
            }
        }
    }

    private func each(_ sql: String, _ front: [Value], _ ids: some Collection<Int>) throws {
        guard !ids.isEmpty else { return }
        try many(sql) { s in for id in ids { try step(s, front + [.int(id)]) } }
    }
    /// Id to time.
    func setCreated(_ times: [Int: Int]) throws {
        guard !times.isEmpty else { return }
        try many("UPDATE pictures SET created=? WHERE id=?") { s in for (id, t) in times { try step(s, [.int(t), .int(id)]) } }
    }
    func setMissing(_ ids: [Int], _ on: Bool) throws { try each("UPDATE pictures SET missing=? WHERE id=?", [.int(on ? 1 : 0)], ids) }
    func setStarred(_ ids: Set<Int>, _ on: Bool) throws { try each("UPDATE pictures SET starred=? WHERE id=?", [.int(on ? 1 : 0)], ids) }
    func setInAlbum(_ album: Int, _ ids: Set<Int>, _ on: Bool) throws {
        try each(on ? "INSERT OR IGNORE INTO album_pictures(album, picture) VALUES(?,?)" : "DELETE FROM album_pictures WHERE album=? AND picture=?", [.int(album)], ids)
    }
    func deleteAlbums(_ ids: [Int]) throws {
        try many("DELETE FROM albums WHERE id=?") { s in
            try run("INSERT OR REPLACE INTO last_ids(name, id) SELECT 'albums', MAX(COALESCE((SELECT MAX(id) FROM albums), 0), COALESCE((SELECT id FROM last_ids WHERE name='albums'), 0))")
            for id in ids { try step(s, [.int(id)]) }
        }
    }
    func addAlbum(_ name: String, parent: Int) throws -> Int {
        var id = 0
        try many("INSERT INTO albums(id, name, parent) VALUES(?, ?, ?)") { s in
            try rows("SELECT 1 + MAX(COALESCE((SELECT MAX(id) FROM albums), 0), COALESCE((SELECT id FROM last_ids WHERE name='albums'), 0))") { id = $0.int(0) }
            try step(s, [.int(id), .text(name), parent == 0 ? .null : .int(parent)])
            try run("INSERT OR REPLACE INTO last_ids(name, id) VALUES('albums', ?)", [.int(id)])
        }
        return id
    }
    /// The same picture under a name that is written with other signs of Unicode.
    func rename(_ id: Int, _ path: String) throws { try run("UPDATE pictures SET path=? WHERE id=?", [.text(path), .int(id)]) }
    func setRule(_ id: Int, _ rule: Rule) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try run("UPDATE albums SET rule=? WHERE id=?", [.text(String(decoding: try e.encode(rule), as: UTF8.self)), .int(id)])
    }
    func setCover(_ album: Int, _ picture: Int) throws { try run("UPDATE albums SET cover=? WHERE id=?", [.int(picture), .int(album)]) }
    func setAlbumStarred(_ id: Int, _ on: Bool) throws { try run("UPDATE albums SET starred=? WHERE id=?", [.int(on ? 1 : 0), .int(id)]) }
    func setFolderStarred(_ path: String, _ on: Bool) throws { try run(on ? "INSERT OR IGNORE INTO starred_folders(path) VALUES(?)" : "DELETE FROM starred_folders WHERE path=?", [.text(path)]) }
    func setOwnOrder(_ album: Int, _ on: Bool) throws { try run("UPDATE albums SET own_order=? WHERE id=?", [.int(on ? 1 : 0), .int(album)]) }
    func setOrder(_ album: Int, _ pictures: [Int]) throws {
        try many("INSERT INTO album_order(album, picture, pos) VALUES(?,?,?)") { s in
            try run("DELETE FROM album_order WHERE album=?", [.int(album)])
            for (n, p) in pictures.enumerated() { try step(s, [.int(album), .int(p), .int(n)]) }
            try run("UPDATE albums SET own_order=1 WHERE id=?", [.int(album)])
        }
    }
    func renameAlbum(_ id: Int, _ name: String) throws { try run("UPDATE albums SET name=? WHERE id=?", [.text(name), .int(id)]) }
}
