import Foundation

/// What the app keeps on the Mac, for telling how much it is and for leaving nothing behind.
enum Leftovers {
    static func bytes(_ urls: [URL]) -> Int {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: keys)).flatMap { $0.isRegularFile == true ? $0.totalFileAllocatedSize : nil } ?? 0 }
        return urls.reduce(0) { sum, u in
            guard let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(keys)) else { return sum + size(u) }
            var n = size(u)
            for case let f as URL in all { n += size(f) }
            return sum + n
        }
    }
    /// The files of the library that this app writes. Somebody may have put something else beside them.
    static func library(_ data: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: data.path)) ?? []
        return names.filter { $0.hasPrefix("library.sqlite") || $0 == "settings.json" || $0 == "albums.json" || $0.hasPrefix("albums-") && $0.hasSuffix(".json") }.sorted().map { data.appendingPathComponent($0) }
    }

    struct Plan: Equatable { var trash: [URL] = [], delete: [URL] = [] }
    /// `home` is the Library folder of the user. The library goes to the Trash, because stars and albums cannot be made again.
    static func plan(data: URL, thumbs: URL, home: URL, id: String) -> Plan {
        var p = Plan()
        guard !id.isEmpty, !id.contains("/"), id.contains(".") else { return p }
        let own = library(data), names = Set(own.map(\.lastPathComponent) + [".DS_Store", thumbs.deletingLastPathComponent().path == data.path ? thumbs.lastPathComponent : ".DS_Store"])
        let all = (try? FileManager.default.contentsOfDirectory(atPath: data.path)) ?? []
        p.trash = own.isEmpty ? [] : all.allSatisfy(names.contains) ? [data] : own
        p.delete = [thumbs] + ["Caches/\(id)", "HTTPStorages/\(id)", "HTTPStorages/\(id).binarycookies", "Saved Application State/\(id).savedState", "Preferences/\(id).plist"].map { home.appendingPathComponent($0) }
        p.delete = p.delete.enumerated().filter { n, u in p.delete.firstIndex { $0.path == u.path } == n }.map(\.element)
        return p
    }
    /// Runs after the process `pid` has ended, because an app writes its settings when it quits.
    @discardableResult static func remove(_ p: Plan, id: String, after pid: Int32, trash: String = "/usr/bin/trash") throws -> Process {
        let s = Process()
        s.executableURL = URL(fileURLWithPath: "/bin/sh")
        s.arguments = ["-c", """
            while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
            id=$2 n=$3 bin=$4; shift 4
            /usr/bin/defaults delete "$id" 2>/dev/null
            while [ "$n" -gt 0 ]; do [ -e "$1" ] && rm -rf -- "$1"; shift; n=$((n - 1)); done
            for f in "$@"; do [ -e "$f" ] && "$bin" "$f"; done
            exit 0
            """, "sh", String(pid), id, String(p.delete.count), trash] + p.delete.map(\.path) + p.trash.map(\.path)
        s.standardInput = FileHandle.nullDevice; s.standardOutput = FileHandle.nullDevice; s.standardError = FileHandle.nullDevice
        try s.run()
        return s
    }
}
