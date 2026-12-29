import Foundation

/// Places every picture of the current view. The same rules as ../src/TileLayout.cpp: change both.
/// Positions are exact for all pictures, so the scroll bar does not jump and the open animation
/// knows where a tile is, also when that tile is not on screen.
struct TileLayout: Sendable {
    enum Mode: String, Sendable, CaseIterable { case tiles, squares, list, film }
    struct Input: Equatable, Sendable {
        var mode = Mode.tiles
        var width = 1048.0      // of the pane, with margins
        var gap = 6.0
        var size = 1.0          // tile size factor, 0.4 to 2.4
        var row = 1.0           // size factor of the rows of the list, 0.7 to 5
        var grouped = false
        var top = 0.0           // room above the pictures, for albums; not in the film strip
        var tall = false        // rows with room for the whole path, for duplicates
    }
    struct Item: Sendable { var aspect: Double; var group: Int }
    struct Heading: Sendable { var pos: Double; var first: Int; var count: Int }

    private(set) var rects: [CGRect] = []
    private(set) var headings: [Heading] = []
    private(set) var length = 0.0   // height, or width for the film strip
    private var across = false

    static func margin(_ mode: Mode, _ gap: Double) -> Double { mode == .list ? 20 : min(20, (gap * 20 / 6).rounded()) }
    static func radius(_ gap: Double) -> Double { min(5, gap) }

    init() {}

    init(_ items: [Item], _ input: Input) {
        across = input.mode == .film
        let n = items.count
        guard n > 0 else { return }
        rects = Array(repeating: .zero, count: n)
        let gap = input.gap, pad = Self.margin(input.mode, gap), snug = pad < 12

        if input.mode == .film {
            let thumb = 72.0, top = input.grouped ? 20.0 : 0
            var x = 4.0
            for i in 0..<n {
                let starts = i == 0 || items[i].group != items[i - 1].group
                if starts && i > 0 { x += 16 - 6 }
                if starts { headings.append(Heading(pos: x, first: i, count: 0)) }
                headings[headings.count - 1].count += 1
                let w = min(260, max(24, (items[i].aspect * thumb).rounded()))
                rects[i] = CGRect(x: x, y: top, width: w, height: thumb)
                x += w + 6
            }
            length = x - 6 + 4
            return
        }

        let room = max(80, input.width - 2 * pad)
        let target = (input.mode == .squares ? 196.0 : 232.0) * input.size
        func share(_ i: Int) -> Double { input.mode == .squares ? 1 : min(4, max(0.3, items[i].aspect)) }
        var y = pad + input.top
        var first = 0
        while first < n {
            var last = first
            while last + 1 < n && items[last + 1].group == items[first].group { last += 1 }
            if first > 0 { y += (snug ? gap : 22) - gap }
            if input.grouped {
                headings.append(Heading(pos: y + (snug ? 16 : 0), first: first, count: last - first + 1))
                y += snug ? 16 + 21 + 8 + gap : 21 + 2 + gap
            }
            if input.mode == .list {
                let h = (input.tall ? 116 * max(1, input.row) : 46 * input.row).rounded()
                for i in first...last {
                    rects[i] = CGRect(x: pad, y: y, width: room, height: h)
                    y += h + 2
                }
            } else {
                var row = first, sum = 0.0
                func close(_ to: Int, _ h: Double, _ full: Bool) {
                    let space = room - gap * Double(to - row), rh = h.rounded()
                    var c = 0.0, x0 = 0.0, x = pad
                    for i in row...to {
                        c += share(i)
                        let x1 = (full ? c / sum * space : c * h).rounded()
                        rects[i] = CGRect(x: x, y: y, width: x1 - x0, height: rh)
                        x += x1 - x0 + gap
                        x0 = x1
                    }
                    y += rh + gap
                    row = to + 1
                    sum = 0
                }
                for i in first...last {
                    sum += share(i)
                    let h = (room - gap * Double(i - row)) / sum
                    if h <= target * 1.12 { close(i, h, true) }
                }
                if row <= last { close(last, min(target, (room - gap * Double(last - row)) / sum), false) }
            }
            first = last + 1
        }
        length = y - (input.mode == .list ? 2 : gap) + pad
    }

    private func start(_ r: CGRect) -> Double { across ? r.minX : r.minY }
    private func end(_ r: CGRect) -> Double { across ? r.maxX : r.maxY }

    /// The first index for which `ok` is false; `ok` must be true for a front part only.
    private func partition(_ from: Int, _ count: Int, _ ok: (Int) -> Bool) -> Int {
        var a = from, b = count
        while a < b { let m = (a + b) / 2; if ok(m) { a = m + 1 } else { b = m } }
        return a
    }

    /// Pictures that touch [from, to].
    func visible(_ from: Double, _ to: Double) -> Range<Int> {
        let a = partition(0, rects.count) { end(rects[$0]) < from }
        return a..<partition(a, rects.count) { start(rects[$0]) <= to }
    }

    func headingAt(_ pos: Double) -> Int { max(0, partition(0, headings.count) { headings[$0].pos <= pos } - 1) }

    /// The picture under a point, or nil in a gap.
    func index(at p: CGPoint) -> Int? {
        let along = across ? p.x : p.y
        return visible(along, along).first { rects[$0].contains(p) }
    }

    func neighbour(_ index: Int, _ dx: Int, _ dy: Int) -> Int {
        let n = rects.count
        guard n > 0 else { return -1 }
        let i = min(n - 1, max(0, index))
        if dx != 0 || across { return min(n - 1, max(0, i + (dx != 0 ? dx : dy))) }
        // Up and down: the picture of the next row whose middle is closest.
        let y = rects[i].minY, mid = rects[i].midX
        var k = i
        while k >= 0 && k < n && rects[k].minY == y { k += dy }
        guard k >= 0 && k < n else { return i }
        let row = rects[k].minY
        var best = k
        while k >= 0 && k < n && rects[k].minY == row {
            if abs(rects[k].midX - mid) < abs(rects[best].midX - mid) { best = k }
            k += dy
        }
        return best
    }
}
