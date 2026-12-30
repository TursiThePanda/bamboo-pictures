import CryptoKit
import Foundation

/// What is known of the content of a file: sums of its beginning and of the whole, and the state of the file they belong to.
struct Sum: Sendable, Equatable { var head = "", whole = "", bytes = 0, modified = 0 }

/// Files with the same content. The same rules as in ../src/Copies.cpp. Nothing here writes to a disk.
enum Copies {
    struct File: Sendable {
        var id: Int, path: String, bytes: Int, modified: Int
        var wanted = true       // without one like this a group is not read
        var known = Sum()       // empty parts are not known yet
    }
    static let headSize = 64 * 1024
    private static let piece = 1024 * 1024

    /// How the disk knows a file. One share can be connected at two places: there the disk is another one, but the number of the file
    /// or its times are the same. A copy can take over the time of the content, the time of the last change of the file it cannot.
    private struct Mark {
        var disk: Int, number: UInt64, content: Int, change: Int
        /// nil for a file that is not there, and for one that only a cloud has: reading it would bring it down.
        init?(_ path: String) {
            var s = stat()
            guard stat(path, &s) == 0, s.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
            disk = Int(s.st_dev); number = s.st_ino
            content = s.st_mtimespec.tv_sec * 1_000_000_000 + s.st_mtimespec.tv_nsec
            change = s.st_ctimespec.tv_sec * 1_000_000_000 + s.st_ctimespec.tv_nsec
        }
        func sameFile(_ o: Mark) -> Bool { content == o.content && ((number != 0 && number == o.number) || (disk != o.disk && change == o.change)) }
    }

    /// Reads a file piece by piece past the cache of the system. nil at the end means that it could not be read to its end.
    final class Reader {
        private let f: Int32
        private var buffer = [UInt8](repeating: 0, count: piece)
        init?(_ path: String) { f = open(path, O_RDONLY | O_CLOEXEC); if f < 0 { return nil }; _ = fcntl(f, F_NOCACHE, 1) }
        deinit { close(f) }
        var size: Int { var s = stat(); return fstat(f, &s) == 0 ? Int(s.st_size) : -1 }
        func next(_ want: Int) -> ArraySlice<UInt8>? {
            var got = 0
            while got < want {
                let n = buffer.withUnsafeMutableBytes { Darwin.read(f, $0.baseAddress! + got, want - got) }
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return nil }
                got += n
            }
            return buffer[..<want]
        }
    }

    static func text(_ d: SHA256.Digest) -> String { d.map { String(format: "%02x", $0) }.joined() }
    /// Empty when it cannot be read to its end.
    static func sum(_ path: String, _ bytes: Int, whole: Bool, _ stop: () -> Bool) -> String {
        guard let r = Reader(path) else { return "" }
        var h = SHA256(), left = whole ? bytes : min(bytes, headSize)
        while left > 0 {
            if stop() { return "" }
            guard let part = r.next(min(left, piece)) else { return "" }
            part.withUnsafeBytes { h.update(bufferPointer: $0) }
            left -= part.count
        }
        return text(h.finalize())
    }

    private static func asKnown(_ f: File) -> Bool {
        guard let v = try? URL(fileURLWithPath: f.path).resourceValues(forKeys: Scan.keys), v.isRegularFile == true else { return false }
        let p = Scan.fresh(f.path, v)
        return p.bytes == f.bytes && p.modified == f.modified
    }

    /// Files that share their size and their beginning have to be read whole.
    private static func settled(_ group: [File]) -> Bool {
        if group.contains(where: { $0.known.head.isEmpty }) { return false }
        let heads = Dictionary(grouping: group, by: \.known.head)
        return heads.values.allSatisfy { $0.count < 2 || $0.allSatisfy { !$0.known.whole.isEmpty } }
    }

    /// Files that are asked for: those that share their size with another one, where a sum is missing.
    static func toRead(_ files: [File]) -> [[File]] {
        Dictionary(grouping: files.filter { $0.bytes > 0 }, by: \.bytes).values.filter { $0.count > 1 && $0.contains(where: \.wanted) && !settled($0) }
    }

    /// Reads them. Every file is told once: with its sums, or with none when it is another path to a file that was already there,
    /// cannot be read or is not what the index knows.
    static func read(_ groups: [[File]], stop: () -> Bool, tell: (Int, Sum) -> Void) {
        for group in groups {
            var files: [File] = [], marks: [Int: [Mark]] = [:], heads: [String: Int] = [:]
            for f in group {
                if stop() { return }
                guard let m = Mark(f.path), asKnown(f), !(marks[m.content]?.contains(where: m.sameFile) ?? false) else { tell(f.id, Sum()); continue }
                marks[m.content, default: []].append(m)
                files.append(f)
            }
            for i in files.indices {
                if files[i].known.head.isEmpty { files[i].known.head = sum(files[i].path, files[i].bytes, whole: false, stop) }
                if stop() { return }
                heads[files[i].known.head, default: 0] += 1
            }
            for var f in files {
                if !f.known.head.isEmpty, f.known.whole.isEmpty, heads[f.known.head]! > 1 {
                    f.known.whole = f.bytes <= headSize ? f.known.head : sum(f.path, f.bytes, whole: true, stop)
                    if stop() { return }
                    if f.known.whole.isEmpty { tell(f.id, Sum()); continue }
                }
                tell(f.id, f.known.head.isEmpty ? Sum() : f.known)
            }
        }
    }

    /// Whether two paths are two files with the same bytes. Two paths to one file are not: with one of them the other would go too.
    static func certain(_ a: String, _ b: String) -> Bool {
        guard a != b, let x = Mark(a), let y = Mark(b), !x.sameFile(y), let f = Reader(a), let g = Reader(b) else { return false }
        var left = f.size
        guard left > 0, left == g.size else { return false }
        while left > 0 {
            let want = min(left, piece)
            guard let p = f.next(want), let q = g.next(want), p == q else { return false }
            left -= want
        }
        return true
    }

    /// "IMG_1 (2).jpg", "IMG_1 copy.jpg", "Copy of IMG_1.jpg" and what the systems write in the other languages of the program
    private static let mark = try! NSRegularExpression(pattern: "(\\(\\d+\\)|[ _-](copy|kopie|kopia|copia|copie)( ?\\(?\\d+\\)?)?)$|^(copy of|kopie|kopia|copia de|copia di|copie de) ", options: .caseInsensitive)
    private static func marked(_ p: Picture) -> Bool {
        let n = (p.name as NSString).deletingPathExtension
        return mark.firstMatch(in: n, range: NSRange(location: 0, length: (n as NSString).length)) != nil
    }
    /// The one to keep comes first: a name without a mark of a copy, the older file, the shorter path.
    static func better(_ a: Picture, _ b: Picture) -> Bool {
        if (a.edited != 0) != (b.edited != 0) { return a.edited != 0 }     // somebody worked on it
        let x = marked(a), y = marked(b)
        if x != y { return y }
        let s = min(a.created, a.modified), t = min(b.created, b.modified)
        if s != t { return s < t }
        let n = a.path.utf16.count, m = b.path.utf16.count
        return n != m ? n < m : a.path < b.path
    }
}

/// Tells a search on another thread to end.
final class CopyStop: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var stopped: Bool { lock.withLock { on } }
    func stop() { lock.withLock { on = true } }
}
