import Foundation

/// Narrows the search. The fields are texts as typed; the same rules as ../src/Filter.cpp.
struct Filter: Codable, Equatable, Sendable {
    /// Dates taken: "2024", "2024-07", "2024-07-15" or "15. 7. 2024".
    var from = "", to = ""
    var minSize = "", maxSize = ""      // MB
    var minMp = "", maxMp = ""          // megapixels
    var kind = "", camera = ""          // exactly
    var shape = ""                      // landscape, portrait or square
    var starred = false

    /// What the texts mean.
    struct Limits {
        var from: Int?, to: Int?, minSize: Double?, maxSize: Double?, minMp: Double?, maxMp: Double?
        var kind = "", camera = "", shape = "", starred = false
        var active = 0              // how many of them narrow something
        var wrong: Set<String> = [] // fields that cannot be understood; they are left out

        func passes(_ p: Picture) -> Bool {
            if active == 0 { return true }
            let size = Double(p.bytes) / 1e6, mp = Double(p.width) * Double(p.height) / 1e6
            if starred && !p.starred { return false }
            if let from, p.taken < from { return false }
            if let to, p.taken > to { return false }
            if let minSize, size < minSize { return false }
            if let maxSize, size > maxSize { return false }
            if let minMp, mp < minMp { return false }
            if let maxMp, mp > maxMp { return false }
            if !kind.isEmpty && (kind == "video" ? !p.video : p.kind != kind) { return false }      // "video": any kind of them
            if !camera.isEmpty && p.camera != camera { return false }
            if !shape.isEmpty {
                guard p.width > 0, p.height > 0 else { return false }
                if shape != (p.width > p.height ? "landscape" : p.width < p.height ? "portrait" : "square") { return false }
            }
            return true
        }
    }

    var limits: Limits {
        var l = Limits()
        func read<T>(_ name: String, _ text: String, _ parse: (String) -> T?) -> T? {
            if text.allSatisfy(\.isWhitespace) { return nil }
            let v = parse(text)
            if v == nil { l.wrong.insert(name) } else { l.active += 1 }
            return v
        }
        l.from = read("from", from) { Self.date($0, end: false) }
        l.to = read("to", to) { Self.date($0, end: true) }
        l.minSize = read("minSize", minSize, Self.number)
        l.maxSize = read("maxSize", maxSize, Self.number)
        l.minMp = read("minMp", minMp, Self.number)
        l.maxMp = read("maxMp", maxMp, Self.number)
        (l.kind, l.camera, l.shape, l.starred) = (kind, camera, shape, starred)
        l.active += [!kind.isEmpty, !camera.isEmpty, !shape.isEmpty, starred].filter { $0 }.count
        return l
    }

    /// The first or last ms of the day, month or year.
    static func date(_ text: String, end: Bool) -> Int? {
        guard text.wholeMatch(of: /\s*[0-9]+(\s*[-.\/ ]\s*[0-9]+){0,2}\s*\.?\s*/) != nil else { return nil }
        var n = text.split { !$0.isNumber }.map(String.init)
        if n[0].count != 4 { n.reverse() }
        guard n[0].count == 4, let y = Int(n[0]), let m = Int(n.count > 1 ? n[1] : "1"), let d = Int(n.count > 2 ? n[2] : "1") else { return nil }
        func start(_ y: Int, _ m: Int, _ d: Int) -> Int? { Grouping.exif(String(format: "%04d:%02d:%02d 00:00:00", y, m, d)) }
        guard let first = start(y, m, d) else { return nil }
        if !end { return first }
        if n.count == 3 { return first + 86_400_000 - 1 }
        return (n.count == 1 ? start(y + 1, 1, 1) : m == 12 ? start(y + 1, 1, 1) : start(y, m + 1, 1)).map { $0 - 1 }
    }
    static func number(_ text: String) -> Double? {
        guard let d = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)), d >= 0, d.isFinite else { return nil }
        return d
    }
}
