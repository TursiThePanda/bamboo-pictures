import Foundation

struct Picture: Sendable, Equatable {
    var id = 0
    var path = ""
    var camera = ""
    var modified = 0        // file time, ms since the epoch
    var bytes = 0
    var width = 0           // as seen, after the orientation mark; 0 = cannot be read
    var height = 0
    var taken = 0           // wall clock time at the place, ms as if it were UTC
    var takenFromFile = false   // no date in the picture, the file date is used
    var starred = false
    var missing = false

    var aspect: Double { width > 0 && height > 0 ? Double(width) / Double(height) : 1 }
    var readable: Bool { width > 0 }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var url: URL { URL(fileURLWithPath: path) }
    var shownFolder: String { (folder as NSString).abbreviatingWithTildeInPath }
}

struct Album: Sendable, Equatable {
    var id: Int
    var parent: Int     // 0 = top
    var name: String
}

/// A row of a tree in the left panel.
struct TreeRow: Identifiable, Equatable, Sendable {
    var key: String         // "album:3" or "folder:/path"
    var album = 0
    var path = ""
    var name: String
    var count: Int
    var depth: Int
    var kids: Bool
    var open: Bool
    var id: String { key }
    var isRoot: Bool { !path.isEmpty && depth == 0 }
}

func isUnder(_ path: String, _ folder: String) -> Bool {
    let p = path.utf8, f = folder.utf8
    guard p.count > f.count, p.starts(with: f) else { return false }
    return f.last == 0x2F || p[p.index(p.startIndex, offsetBy: f.count)] == 0x2F
}
