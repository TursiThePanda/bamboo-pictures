import CryptoKit
import Foundation

/// What is known about the data inside of a file. See Decoder/FileCheck.swift.
enum Health: String, Sendable {
    case whole          // all data were gone through and fit
    case opens          // it opens and nothing is missing, more cannot be told
    case damaged
    case unknown        // not checked: the Mac does not read the kind, or could not be asked
}

/// Copies pictures and videos from a card, a disk or a folder. Nothing is ever written there. A copy gets its name only when
/// it was read back from the disk and is the same as the original, and never over another file.
struct Import: Sendable {
    /// How the folders under the chosen one are named.
    enum Folders: String, Sendable, CaseIterable { case day, month, dayNamed, named, none }
    /// camera: the name stays. date: "2026-12-30 14-05-33", by the date of the picture. custom: as `pattern` says.
    enum Names: String, Sendable, CaseIterable { case camera, date, custom }
    /// What a pattern can hold, written as "{date}". Everything else in it is taken as it is.
    /// number: the digits at the end of the name from the camera, 0042 of IMG_0042. counter: 001, 002 within one import.
    enum Part: String, Sendable, CaseIterable { case name, date, time, number, counter }

    struct File: Sendable, Equatable {
        var path: String, bytes: Int, modified: Int
        var taken = 0           // as in Picture
        var dated = false       // the date is from the picture and not from the file
        var name: String { (path as NSString).lastPathComponent }
        var ending: String { (path as NSString).pathExtension.lowercased() }
        var video: Bool { Import.videos.contains(ending) }
    }
    /// A file that was imported once. The sum is the one of the original, so what happens to the copy later does not matter.
    struct Past: Sendable, Equatable { var name: String, bytes: Int, modified: Int, head: String, whole: String, place: String, health: Health, when: Int }

    enum Problem: Error, Equatable {
        case lost                   // the disk with the copies went away
        case source                 // the original cannot be read
        case unsteady               // it reads differently each time
        case differs                // the copy did not come out the same, twice
        case full
        case disk(String)
    }
    struct Done: Sendable { var file: File, copy: String, second = "", past: Past }
    struct Outcome: Sendable {
        var done: [Done] = [], failed: [(file: File, why: Problem)] = []
        var left = 0            // not begun or given up, because of a stop
        var ended = End.finished
        var at = ""             // the chosen folder whose disk is full or gone
        enum End: Sendable { case finished, stopped, gone, full, lost }      // gone: the card, lost: the disk that the copies go to
    }
    struct Progress: Sendable, Equatable { var files = 0, of = 0, bytes = 0, ofBytes = 0 }

    static let videos = Metadata.videos
    /// What cameras write beside the pictures: lists, small previews, settings. Any other kind left on the card is told,
    /// because it may be a picture, a film or a recording that the app does not know.
    static let beside: Set<String> = ["", "thm", "xml", "ctg", "ind", "inp", "bdm", "bup", "ifo", "cpi", "mpl", "bnp", "int", "dat", "db", "ini", "log", "lrv", "aae", "xmp"]
    static let prefix = ".bamboo-import-"

    var source: String, folder: String
    var folders = Folders.day
    var name = ""
    var names = Names.camera
    var pattern = ""
    /// Another folder that gets the same. A file is done only when both copies are there and the same as the original. "" = none
    var second = ""

    // MARK: Looking

    struct Found: Sendable { var files: [File] = []; var others: [String: Int] = [:]; var skipped = 0 }      // skipped: folders that cannot be read
    static func look(_ top: String, _ kinds: Set<String> = Metadata.suffixes, stop: () -> Bool = { false }) -> Found {
        var out = Found(), todo = [top]
        while let folder = todo.popLast(), !stop() {
            guard let entries = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder, isDirectory: true), includingPropertiesForKeys: Array(Scan.keys)) else { out.skipped += 1; continue }
            for e in entries {
                let name = e.lastPathComponent
                guard !name.hasPrefix("."), let v = try? e.resourceValues(forKeys: Scan.keys), v.isSymbolicLink != true else { continue }
                let path = folder.hasSuffix("/") ? folder + name : folder + "/" + name
                if v.isDirectory == true {
                    // The system takes the folder with the videos of a camcorder for one document.
                    let package = v.isPackage == true && !["AVCHD", "BDMV"].contains((name as NSString).deletingPathExtension.uppercased())
                    if !Scan.never.contains(name), !name.hasSuffix(".photoslibrary"), !package { todo.append(path) }
                    continue
                }
                guard v.isRegularFile == true else { continue }
                let end = e.pathExtension.lowercased()
                guard kinds.contains(end), (v.fileSize ?? 0) > 0 else { out.others[end, default: 0] += 1; continue }
                let p = Scan.fresh(path, v)
                out.files.append(File(path: path, bytes: p.bytes, modified: p.modified, taken: Grouping.wallClock(p.modified)))
            }
        }
        out.files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return out
    }

    /// Those that are in the history or in the library already. A size that nobody has needs no reading. When the name, the time,
    /// the size and the beginning are the ones of the history, it is the same file. Anything less has to be the same to the last byte.
    /// `learned`: files of the library that were found this way, to know them at once the next time.
    static func known(_ files: [File], past: [Past], library: [(path: String, sum: Sum)], stop: () -> Bool = { false }) -> (known: [String: Health], learned: [Past]) {
        let past = Dictionary(grouping: past, by: \.bytes), library = Dictionary(grouping: library, by: \.sum.bytes)
        var out: [String: Health] = [:], learned: [Past] = [], heads: [String: String] = [:], wholes: [String: String] = [:]
        func sum(_ path: String, _ bytes: Int, whole: Bool) -> String {
            if let s = whole ? wholes[path] : heads[path] { return s }
            let s = Copies.sum(path, bytes, whole: whole, stop)
            if whole { wholes[path] = s } else { heads[path] = s }
            return s
        }
        for f in files {
            if stop() { break }
            let old = past[f.bytes] ?? [], mine = library[f.bytes] ?? []
            if old.isEmpty && mine.isEmpty { continue }
            let head = sum(f.path, f.bytes, whole: false)
            if head.isEmpty { continue }
            let near = old.filter { $0.head == head }
            if let p = near.first(where: { $0.name == f.name && $0.modified == f.modified }) { out[f.path] = p.health; continue }
            if !near.isEmpty {
                let whole = sum(f.path, f.bytes, whole: true)
                if !whole.isEmpty, let p = near.first(where: { $0.whole == whole }) { out[f.path] = p.health; continue }
            }
            for p in mine {
                guard (p.sum.head.isEmpty ? sum(p.path, f.bytes, whole: false) : p.sum.head) == head else { continue }
                let whole = sum(f.path, f.bytes, whole: true)
                guard !whole.isEmpty, (p.sum.whole.isEmpty ? sum(p.path, f.bytes, whole: true) : p.sum.whole) == whole else { continue }
                out[f.path] = .unknown
                learned.append(Past(name: f.name, bytes: f.bytes, modified: f.modified, head: head, whole: whole, place: p.path, health: .unknown, when: now))
                break
            }
        }
        return (out, learned)
    }
    static var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

    // MARK: Places

    static func goodName(_ n: String) -> String {
        let t = n.trimmingCharacters(in: .whitespacesAndNewlines).filter { !"/:\\\0".contains($0) }
        return String(t.drop { $0 == "." }.prefix(120)).trimmingCharacters(in: .whitespaces)
    }
    /// The folder of a file, under the chosen one.
    func place(_ taken: Int) -> String { place(taken, in: folder) }
    func place(_ taken: Int, in folder: String) -> String {
        let d = Grouping.day(taken), year = String(format: "%04d", d.year), name = Self.goodName(name)
        let inside = switch folders {
        case .day: "\(year)/\(d.iso)"
        case .month: "\(year)/\(year)-\(String(format: "%02d", d.month))"
        case .dayNamed: name.isEmpty ? "\(year)/\(d.iso)" : "\(year)/\(d.iso) \(name)"
        case .named: name
        case .none: ""
        }
        return inside.isEmpty ? folder : (folder as NSString).appendingPathComponent(inside)
    }
    /// Files that belong together, such as a raw picture and its JPEG, keep one name and one folder.
    static func together(_ files: [File]) -> [[File]] {
        var groups: [[File]] = [], at: [String: Int] = [:]
        for f in files {
            let key = (f.path as NSString).deletingPathExtension
            if let i = at[key] { groups[i].append(f) } else { at[key] = groups.count; groups.append([f]) }
        }
        return groups
    }
    /// The name of a copy, without the ending. All files of one shot get the same.
    func base(_ file: File, _ taken: Int, _ at: Int = 1, of: Int = 1) -> String {
        let old = (file.name as NSString).deletingPathExtension
        if names == .camera { return old }
        let s = ((taken / 1000) % 86_400 + 86_400) % 86_400, day = Grouping.day(taken).iso, time = String(format: "%02d-%02d-%02d", s / 3600, s / 60 % 60, s % 60)
        if names == .date { return day + " " + time }
        let counter = String(format: "%0\(max(3, String(of).count))d", at), digits = String(old.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        // In one pass, so that a name with braces in it is not filled in again.
        var out = "", rest = Substring(pattern)
        while let i = rest.firstIndex(of: "{") {
            out += rest[..<i]
            guard let j = rest[i...].firstIndex(of: "}"), let p = Part(rawValue: String(rest[rest.index(after: i)..<j])) else { out.append("{"); rest = rest[rest.index(after: i)...]; continue }
            switch p { case .name: out += old; case .date: out += day; case .time: out += time; case .number: out += digits.isEmpty ? counter : digits; case .counter: out += counter }
            rest = rest[rest.index(after: j)...]
        }
        // Disks take 255 bytes, with the ending, a number and the name of the edits beside it.
        var name = Self.goodName(out + rest)
        while name.utf8.count > 200 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? old : name
    }
    static func stem(_ file: File, _ n: Int, _ base: String? = nil) -> String {
        let s = base ?? (file.name as NSString).deletingPathExtension, e = (file.name as NSString).pathExtension, m = n == 0 ? s : "\(s) (\(n))"
        return e.isEmpty ? m : "\(m).\(e)"
    }

    /// Both folders are on the same disk, so the second copy does not help when that disk breaks.
    var oneDisk: Bool {
        var a = stat(), b = stat()
        return !second.isEmpty && stat(folder, &a) == 0 && stat(second, &b) == 0 && a.st_dev == b.st_dev
    }
    /// Bytes that are free there; nil when the disk does not tell. The folder may not be there yet.
    static func free(_ folder: String) -> Int? {
        var f = folder, s = statfs()
        while statfs(f, &s) != 0 { let up = (f as NSString).deletingLastPathComponent; if up == f || up.isEmpty { return nil }; f = up }
        return s.f_blocks == 0 ? nil : Int(s.f_bavail) * Int(s.f_bsize)
    }

    // MARK: Copying

    /// For the tests: what can go wrong with a disk.
    struct Faults: Sendable {
        var copied: (@Sendable (String) -> Void)?       // the copy is written and not read back yet
        var ready: (@Sendable (String) -> Void)?        // before it gets its name
    }

    /// Blocks its thread. `each` is told of every file that is there for good, before the next step, on some thread.
    func run(_ files: [File], with reader: ImageReading, stop: CopyStop, faults: Faults = Faults(), each: @escaping @Sendable (Done) -> Void, progress: @escaping @Sendable (Progress) -> Void) -> Outcome {
        let lock = NSLock(), room = DispatchSemaphore(value: 4), checks = DispatchGroup()
        let queue = DispatchQueue(label: "import.check", qos: .userInitiated, attributes: .concurrent), few = DispatchSemaphore(value: 2)
        nonisolated(unsafe) var out = Outcome(), state = Progress(files: 0, of: files.count, bytes: 0, ofBytes: files.reduce(0) { $0 + $1.bytes }), told = Date.distantPast
        var used: Set<String> = []       // names that were given and may not be on the disk yet
        @Sendable func tell(_ bytes: Int, _ ready: Int = 0) {
            let p: Progress? = lock.withLock {
                state.bytes += bytes; state.files += ready
                guard ready > 0 || -told.timeIntervalSinceNow > 0.1 else { return nil }
                told = Date()
                return state
            }
            if let p { progress(p) }
        }
        @Sendable func end(_ e: Outcome.End, _ at: String = "") { lock.withLock { if out.ended == .finished { out.ended = e; out.at = at } } }
        @Sendable func over() -> Bool { if stop.stopped { end(.stopped) }; return lock.withLock { out.ended != .finished } }
        var first = stat()
        let disk = stat(source, &first) == 0 ? first.st_dev : -1
        // The folder at the place of a disk can still be there when the disk is not. Copies must never land in it.
        func device(_ folder: String) -> dev_t { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true); return stat(folder, &first) == 0 ? first.st_dev : -1 }
        let target = device(folder), other = second.isEmpty ? -1 : device(second)
        @Sendable func isOff(_ path: String, _ disk: dev_t) -> Bool { var s = stat(); return disk != -1 && (stat(path, &s) != 0 || s.st_dev != disk) }
        @Sendable func lost(_ path: String) -> Bool { isOff(path, target) }
        /// The second folder has its own troubles, and the summary has to say which of the two it was.
        @Sendable func inSecond<T>(_ work: () throws -> T) throws -> T {
            do { return try work() } catch let e where !(e is CancellationError) {
                var why = e as? Problem ?? (Self.isFull(e) ? .full : .disk(e.localizedDescription))
                if why == .source { why = .disk(String(cString: strerror(EIO))) }        // it read the first copy, not the card
                if lost(folder) { throw Problem.lost }       // it was the first one that could not be read
                if isOff(second, other) { why = .lost }
                throw Second(why: why)
            }
        }
        @Sendable func away() -> Bool { var s = stat(); return stat(source, &s) != 0 || s.st_dev != disk }
        @Sendable func give(up f: File, _ e: Error) {
            let two = e as? Second
            var why = two?.why ?? e as? Problem ?? .disk(e.localizedDescription), at = two == nil ? folder : second
            if two == nil, why != .source, lost(folder) { why = .lost; at = folder }
            if case .disk(let t) = why, !second.isEmpty { why = .disk("\((at as NSString).lastPathComponent): \(t)") }
            // A card that was pulled out makes every file fail. One word about it is enough.
            var s = stat()
            var gone = away()
            if !gone, why == .source, lstat(f.path, &s) != 0 { usleep(300_000); gone = away() }       // the folder of a disk stays a moment longer than its files
            if over() || gone || why == .full || why == .lost { if why == .lost { end(.lost, at) } else if gone { end(.gone) } else if why == .full { end(.full, at) }; lock.withLock { out.left += 1 } } else { lock.withLock { out.failed.append((f, why)) } }
        }
        var cleaned: Set<String> = []

        let groups = Self.together(files)
        for (at, group) in groups.enumerated() {
            let dated = group.first(where: \.dated) ?? group[0], place = place(dated.taken), beside = second.isEmpty ? nil : self.place(dated.taken, in: second), base = base(dated, dated.taken, at + 1, of: groups.count)
            var number: Int?
            for f in group {
                if over() { lock.withLock { out.left += 1 }; continue }
                do {
                    if lost(folder) { throw Problem.lost }
                    do { try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true) } catch { throw Self.isFull(error) ? Problem.full : Problem.disk(error.localizedDescription) }
                    if cleaned.insert(place).inserted { Self.clean(place) }
                    if let beside {
                        try inSecond { if isOff(second, other) { throw Problem.lost }; try FileManager.default.createDirectory(atPath: beside, withIntermediateDirectories: true) }
                        if cleaned.insert(beside).inserted { Self.clean(beside) }
                    }
                    if number == nil {
                        number = (0..<10_000).first { n in group.allSatisfy { g in
                            let name = Self.stem(g, n, base)
                            return [place, beside].compactMap { $0 }.allSatisfy { let p = ($0 as NSString).appendingPathComponent(name); return !used.contains(p.lowercased()) && Self.isFree(p) }
                        } } ?? 0
                        for g in group { for p in [place, beside].compactMap({ $0 }) { used.insert((p as NSString).appendingPathComponent(Self.stem(g, number!, base)).lowercased()) } }
                    }
                    let n = number!
                    room.wait()
                    if over() { room.signal(); lock.withLock { out.left += 1 }; continue }
                    let temp = (place as NSString).appendingPathComponent(Self.prefix + UUID().uuidString)
                    let sum: Sum
                    do { sum = try Self.copy(f, temp, stop: { over() }, faults) { tell($0) } } catch { unlink(temp); room.signal(); throw error }
                    checks.enter()
                    queue.async {
                        let temp2 = beside.map { ($0 as NSString).appendingPathComponent(Self.prefix + UUID().uuidString) }
                        defer { room.signal(); checks.leave() }
                        few.wait(); defer { few.signal() }
                        do {
                            if over() { throw CancellationError() }
                            var sum = sum, health = reader.check(temp, kind: f.ending)
                            // It may be the reading of the card that went wrong and not the file.
                            if health == .damaged {
                                let again = Copies.sum(f.path, f.bytes, whole: true) { over() }
                                if again.isEmpty { throw Problem.source }
                                if again != sum.whole {
                                    unlink(temp)
                                    sum = try Self.copy(f, temp, stop: { over() }, faults) { _ in }
                                    guard Copies.sum(f.path, f.bytes, whole: true, { over() }) == sum.whole else { throw Problem.unsteady }
                                    health = reader.check(temp, kind: f.ending)
                                }
                            }
                            if over() { throw CancellationError() }
                            // The second one is made of the first, which is known to be good, so the card is read only once.
                            if let temp2 {
                                try inSecond {
                                    var from = f; from.path = temp
                                    let two = try Self.copy(from, temp2, stop: { over() }, faults) { _ in }
                                    if two.whole != sum.whole { throw Problem.differs }
                                }
                                if over() { throw CancellationError() }
                            }
                            faults.ready?(temp)
                            if lost(place) { throw Problem.lost }
                            // The second gets its name first. When the other one then fails, only a good copy too many is left, and the file counts as not imported.
                            var copy2 = ""
                            if let temp2, let beside {
                                copy2 = try inSecond { if isOff(beside, other) { throw Problem.lost }; return try Self.name(temp2, beside, f, n, base) }
                                Self.settle(beside)
                            }
                            let copy = try Self.name(temp, place, f, n, base)
                            Self.settle(place)
                            let done = Done(file: f, copy: copy, second: copy2, past: Past(name: f.name, bytes: f.bytes, modified: f.modified, head: sum.head, whole: sum.whole, place: copy, health: health, when: Self.now))
                            lock.withLock { out.done.append(done) }
                            each(done)
                        } catch { unlink(temp); if let temp2 { unlink(temp2) }; give(up: f, error) }
                        tell(0, 1)
                    }
                } catch { give(up: f, error); tell(0, 1) }
            }
        }
        checks.wait()
        // Files that failed while the card was going away are not broken. They are only there.
        if lock.withLock({ out.failed.contains { $0.why == .source } }), away() {
            lock.withLock { let n = out.failed.count; out.failed.removeAll { $0.why == .source }; out.left += n - out.failed.count; if out.ended == .finished { out.ended = .gone } }
        }
        return lock.withLock { out }
    }

    private struct Second: Error { var why: Problem }
    /// The name itself goes to the disk too, before the history knows of it.
    private static func settle(_ folder: String) { let d = open(folder, O_RDONLY | O_CLOEXEC); if d >= 0 { fsync(d); close(d) } }
    private static func isFree(_ path: String) -> Bool { var s = stat(); return lstat(path, &s) != 0 && lstat(Edits.file(path), &s) != 0 }
    private static func isFull(_ e: Error) -> Bool {
        let n = e as NSError, under = n.userInfo[NSUnderlyingErrorKey] as? NSError
        return (e as? CocoaError)?.code == .fileWriteOutOfSpace || [n, under].contains { $0?.domain == NSPOSIXErrorDomain && [ENOSPC, EDQUOT].contains(Int32($0!.code)) }
    }
    private static func fault() -> Problem { errno == ENOSPC || errno == EDQUOT ? .full : .disk(String(cString: strerror(errno))) }

    /// What an import left behind that was cut off, as by a loss of power. A day old: another one may be running.
    private static func clean(_ folder: String) {
        for n in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where n.hasPrefix(prefix) {
            var s = stat()
            let path = (folder as NSString).appendingPathComponent(n)
            if lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, time(nil) - s.st_ctimespec.tv_sec > 86_400 { unlink(path) }
        }
    }

    /// Writes the copy, sends it to the disk and reads it back past the cache. The sums are the ones of the original.
    private static func copy(_ f: File, _ temp: String, stop: () -> Bool, _ faults: Faults, _ progress: (Int) -> Void) throws -> Sum {
        for turn in 0..<2 {
            let sum = try write(f, temp, stop, turn == 0 ? progress : { _ in })
            faults.copied?(temp)
            let back = Copies.sum(temp, f.bytes, whole: true, stop)
            if stop() { throw CancellationError() }
            var s = stat()
            if back == sum.whole, lstat(temp, &s) == 0, Int(s.st_size) == f.bytes {
                let day = { (ms: Int) in Date(timeIntervalSince1970: Double(ms) / 1000) }
                // The time of the card, so that a picture without a date in it keeps the right one.
                try? FileManager.default.setAttributes([.modificationDate: day(f.modified), .creationDate: day(f.modified)], ofItemAtPath: temp)
                return sum
            }
            unlink(temp)
        }
        throw Problem.differs
    }
    private static func write(_ f: File, _ temp: String, _ stop: () -> Bool, _ progress: (Int) -> Void) throws -> Sum {
        guard let r = Copies.Reader(f.path), r.size == f.bytes else { throw Problem.source }
        let out = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard out >= 0 else { throw fault() }
        var closed = false
        defer { if !closed { close(out) } }
        _ = fcntl(out, F_NOCACHE, 1)
        var whole = SHA256(), head = "", left = f.bytes, done = 0
        while left > 0 {
            if stop() { throw CancellationError() }
            guard let part = r.next(min(left, 1 << 20)) else { throw Problem.source }
            try part.withUnsafeBytes { b in
                if done == 0 { head = Copies.text(SHA256.hash(data: UnsafeRawBufferPointer(rebasing: b.prefix(Copies.headSize)))) }
                whole.update(bufferPointer: b)
                var at = 0
                while at < b.count {
                    let n = Darwin.write(out, b.baseAddress! + at, b.count - at)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { throw fault() }
                    at += n
                }
            }
            done += part.count; left -= part.count
            progress(part.count)
        }
        // Not every disk of a network knows the stronger one.
        if fcntl(out, F_FULLFSYNC) != 0 && fsync(out) != 0 { throw fault() }
        closed = true
        if close(out) != 0 { throw fault() }        // a server may tell only now that it is full
        return Sum(head: head, whole: Copies.text(whole.finalize()), bytes: f.bytes, modified: f.modified)
    }
    private static func name(_ temp: String, _ folder: String, _ f: File, _ from: Int, _ base: String) throws -> String {
        for n in from..<from + 10_000 {
            let to = (folder as NSString).appendingPathComponent(stem(f, n, base))
            if !isFree(to) { continue }
            if renamex_np(temp, to, UInt32(RENAME_EXCL)) == 0 { return to }
            if errno == EEXIST { continue }
            guard errno == ENOTSUP || errno == EINVAL else { throw fault() }
            // This disk cannot promise it. moveItem looks once more and refuses.
            do { try FileManager.default.moveItem(atPath: temp, toPath: to); return to } catch CocoaError.fileWriteFileExists { continue } catch { throw Problem.disk(error.localizedDescription) }
        }
        throw Problem.disk(String(cString: strerror(EEXIST)))
    }
}
