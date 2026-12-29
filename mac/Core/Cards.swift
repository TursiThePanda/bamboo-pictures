import Foundation

/// The rule of a smart album: a saved search. Kept as JSON in the index, so names of fields must stay.
struct Rule: Codable, Equatable, Sendable {
    var filter = Filter()
    var search = ""
    var within = "all"      // the place it was made in: all, starred, album:3 or folder:/path
}

/// An album or a folder shown as a tile above the pictures.
struct Card: Equatable, Sendable, Identifiable {
    enum Kind: Sendable { case album, smart, folder }
    var key: String         // also the scope it opens
    var kind = Kind.album
    var name = ""
    var detail = ""
    var count = 0
    var cover: Picture?
    var starred = false
    var away = false        // a folder on a disk that is not connected
    var id: String { key }
    var album: Int { kind == .folder ? 0 : Int(key.dropFirst(6)) ?? 0 }
}

/// Places of the cards: a grid that does not stretch when there are few of them.
struct CardLayout: Sendable {
    static let pad = 20.0, text = 42.0, between = 14.0, below = 18.0
    private(set) var rects: [CGRect] = []
    private(set) var columns = 1
    private(set) var bottom = 0.0       // 0 without cards

    init() {}
    init(_ count: Int, width: Double, size: Double) {
        guard count > 0 else { return }
        let room = max(80, width - 2 * Self.pad)
        columns = max(1, Int((room + Self.between) / (225 * size + Self.between)))
        let w = (room - Self.between * Double(columns - 1)) / Double(columns), h = (w * 0.73).rounded() + Self.text
        rects = (0..<count).map { i in
            let x = Self.pad + Double(i % columns) * (w + Self.between)
            return CGRect(x: x.rounded(), y: Self.pad + Double(i / columns) * (h + Self.below), width: (x + w).rounded() - x.rounded(), height: h)
        }
        bottom = rects.last!.maxY
    }
    func index(at p: CGPoint) -> Int? { rects.firstIndex { $0.contains(p) } }
}
