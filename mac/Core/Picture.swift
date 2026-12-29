import Foundation

struct Picture: Sendable, Equatable {
    var id = 0
    var path = ""
    var camera = ""
    var modified = 0        // file time, ms since the epoch
    var created = 0         // the same; the time of change where the disk does not know it
    var bytes = 0
    var width = 0           // as seen, after the orientation mark; 0 = cannot be read
    var height = 0
    var taken = 0           // wall clock time at the place, ms as if it were UTC
    var takenFromFile = false   // no date in the picture, the file date is used
    var edited = 0          // time of the file with its edits, ms; 0 = none. The size is then the one after them
    var starred = false
    var missing = false
    var seen = 0            // the last scan of this run that found the file; not kept
    var shut = false        // the file could not be read now; not kept

    var aspect: Double { width > 0 && height > 0 ? Double(width) / Double(height) : 1 }
    var readable: Bool { width > 0 }
    var name: String { (path as NSString).lastPathComponent }
    var kind: String {
        let s = (path as NSString).pathExtension.lowercased()
        return ["jpeg": "jpg", "tif": "tiff", "heif": "heic"][s] ?? s
    }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var url: URL { URL(fileURLWithPath: path) }
    var shownFolder: String { (folder as NSString).abbreviatingWithTildeInPath }
}

/// What the pictures are sorted by. The same names as in ../src/Library.cpp.
enum Sorting: String, Sendable, CaseIterable {
    case taken, created, modified, added, name, size, kind, dimensions
    var title: String { tr(["Date Taken", "Date Created", "Date Modified", "Added to Library", "Name", "Size", "Kind", "Dimensions"][Self.allCases.firstIndex(of: self)!]) }
    var isDate: Bool { self == .taken || self == .created || self == .modified }
    var usuallyAscending: Bool { self == .name || self == .kind }
}

struct Album: Sendable, Equatable {
    var id: Int
    var parent: Int     // 0 = top
    var name: String
    var cover = 0       // a picture, 0 = the app picks one
    var starred = false
    var ownOrder = false
    var rule: Rule?     // a smart album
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
    var smart = false
    var starred = false
    var id: String { key }
    var isRoot: Bool { !path.isEmpty && depth == 0 }
}

func isUnder(_ path: String, _ folder: String) -> Bool {
    let p = path.utf8, f = folder.utf8
    guard p.count > f.count, p.starts(with: f) else { return false }
    return f.last == 0x2F || p[p.index(p.startIndex, offsetBy: f.count)] == 0x2F
}
