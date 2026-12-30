import SwiftUI

enum CurveChannel: CaseIterable {
    case all, red, green, blue
    var title: String { switch self { case .all: tr("All"); case .red: tr("Red"); case .green: tr("Green"); case .blue: tr("Blue") } }
    var key: WritableKeyPath<Edits.Look.Curves, [Edits.Look.Point]> { switch self { case .all: \.all; case .red: \.red; case .green: \.green; case .blue: \.blue } }
    var colour: Color { switch self { case .all: .primary; case .red: Color(red: 0.95, green: 0.3, blue: 0.28); case .green: Color(red: 0.3, green: 0.78, blue: 0.35); case .blue: Color(red: 0.3, green: 0.55, blue: 1) } }
    var place: Int { Self.allCases.firstIndex(of: self)! * 256 }
}

/// How many points of the picture have each value, dark at the left.
enum HistogramShape {
    /// The highest places are cut off: a black sky would press all the rest to the ground.
    static func path(_ counts: ArraySlice<Int>, _ size: CGSize) -> Path {
        let v = Array(counts), inner = v.dropFirst(2).dropLast(2).sorted(), top = Double(max(1, inner.isEmpty ? 1 : inner[inner.count * 98 / 100])) * 1.15
        return Path { p in
            p.move(to: CGPoint(x: 0, y: size.height))
            for (i, n) in v.enumerated() { p.addLine(to: CGPoint(x: size.width * Double(i) / Double(max(1, v.count - 1)), y: size.height * (1 - min(1, Double(n) / top)))) }
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            p.closeSubpath()
        }
    }
}
struct HistogramView: View {
    let counts: [Int]
    var body: some View {
        Canvas { c, size in
            guard counts.count == 1024 else { return }
            c.fill(HistogramShape.path(counts[0..<256], size), with: .color(.primary.opacity(0.22)))
            for ch in [CurveChannel.red, .green, .blue] { c.stroke(HistogramShape.path(counts[ch.place..<ch.place + 256], size), with: .color(ch.colour.opacity(0.85)), lineWidth: 1) }
        }
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8)).clipShape(RoundedRectangle(cornerRadius: 8))
        .help(tr("Dark at the left, light at the right")).accessibilityLabel(tr("Histogram"))
    }
}

struct CurveView: View {
    @ObservedObject var model: EditorModel
    let channel: CurveChannel
    @State private var held: Int?
    #if TESTING
    static var frame = CGRect.zero      // in the window, from the top
    #endif
    @State private var pressed = false
    private typealias Point = Edits.Look.Point
    private typealias Curves = Edits.Look.Curves
    private var points: [Point] { let p = model.edits.look.curves[keyPath: channel.key]; return p.isEmpty ? Curves.straight : p }
    private func put(_ p: [Point]) { model.change { $0.look.curves[keyPath: channel.key] = p } }

    private nonisolated static let edge = 7.0       // room for half a point at the sides
    private nonisolated func spot(_ p: Point, _ size: CGSize) -> CGPoint { CGPoint(x: Self.edge + p.x * (size.width - 2 * Self.edge), y: Self.edge + (1 - p.y) * (size.height - 2 * Self.edge)) }
    private nonisolated func value(_ q: CGPoint, _ size: CGSize) -> Point { Point(x: min(1, max(0, (q.x - Self.edge) / (size.width - 2 * Self.edge))), y: min(1, max(0, 1 - (q.y - Self.edge) / (size.height - 2 * Self.edge)))) }

    var body: some View {
        Canvas { c, size in
            let inner = CGRect(origin: .zero, size: size).insetBy(dx: Self.edge, dy: Self.edge)
            if model.histogram.count == 1024 { c.fill(HistogramShape.path(model.histogram[channel.place..<channel.place + 256], inner.size).offsetBy(dx: inner.minX, dy: inner.minY), with: .color(channel.colour.opacity(0.18))) }
            var grid = Path(inner)
            func line(_ a: Point, _ b: Point) { grid.move(to: spot(a, size)); grid.addLine(to: spot(b, size)) }
            for k in 1...3 { let v = Double(k) / 4; line(Point(x: v, y: 0), Point(x: v, y: 1)); line(Point(x: 0, y: v), Point(x: 1, y: v)) }
            line(Point(x: 0, y: 0), Point(x: 1, y: 1))
            c.stroke(grid, with: .color(.primary.opacity(0.13)), lineWidth: 1)
            let p = points, f = Curves.line(p)
            c.stroke(Path { l in l.addLines((0...100).map { let x = Double($0) / 100; return spot(Point(x: x, y: f(x)), size) }) }, with: .color(channel.colour), lineWidth: 2)
            for (i, q) in p.enumerated() {
                let m = spot(q, size), r = CGRect(x: m.x - 5, y: m.y - 5, width: 10, height: 10)
                c.fill(Path(ellipseIn: r), with: .color(i == held ? channel.colour : Color(nsColor: .windowBackgroundColor))); c.stroke(Path(ellipseIn: r), with: .color(channel.colour), lineWidth: 2)
            }
        }
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        .overlay { CurveMouse(down: down, drag: drag, up: up) }
        .accessibilityLabel(tr("Curve"))
        #if TESTING
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).insetBy(dx: Self.edge, dy: Self.edge) } action: { Self.frame = $0 }
        #endif
    }
    private func near(_ q: CGPoint, _ size: CGSize) -> Int? {
        points.enumerated().map { ($0.offset, hypot(spot($0.element, size).x - q.x, spot($0.element, size).y - q.y)) }.min { $0.1 < $1.1 }.flatMap { $0.1 < 13 ? $0.0 : nil }
    }
    private func down(_ q: CGPoint, _ size: CGSize, _ clicks: Int) {
        var p = points
        if clicks == 2 {
            if let i = near(q, size), i > 0, i < p.count - 1 { p.remove(at: i); put(Curves.sane(p)) }
            return
        }
        model.begin()
        pressed = true
        held = near(q, size)
        guard held == nil else { return }
        // Only on the line, so that a click beside it changes nothing.
        let x = value(q, size).x, y = Curves.line(p)(x)
        guard p.count < Curves.most, abs(spot(Point(x: x, y: y), size).y - q.y) < 16, let i = p.firstIndex(where: { $0.x > x }), i > 0, x - p[i - 1].x > 0.02, p[i].x - x > 0.02 else { return }
        p.insert(Point(x: x, y: y), at: i)
        held = i
        put(p)
    }
    private func drag(_ q: CGPoint, _ size: CGSize) {
        var p = points
        guard pressed, let i = held, p.indices.contains(i) else { return }
        let low = i == 0 ? 0 : p[i - 1].x + 0.02, high = i == p.count - 1 ? 1 : p[i + 1].x - 0.02, v = value(q, size)
        p[i] = Point(x: min(high, max(low, v.x)), y: v.y)
        put(p)
    }
    private func up() {
        guard pressed else { return }
        if Curves.sane(points).isEmpty, !model.edits.look.curves[keyPath: channel.key].isEmpty { put([]) }
        model.end()
        held = nil; pressed = false
    }
}

/// The mouse as AppKit gives it: the first press counts, and a double click is told from two single ones.
private struct CurveMouse: NSViewRepresentable {
    let down: (CGPoint, CGSize, Int) -> Void, drag: (CGPoint, CGSize) -> Void, up: () -> Void
    final class Pad: NSView {
        var owner: CurveMouse?
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        override func mouseDown(with e: NSEvent) { owner?.down(convert(e.locationInWindow, from: nil), bounds.size, e.clickCount) }
        override func mouseDragged(with e: NSEvent) { owner?.drag(convert(e.locationInWindow, from: nil), bounds.size) }
        override func mouseUp(with e: NSEvent) { owner?.up() }
    }
    func makeNSView(context: Context) -> Pad { let p = Pad(); p.owner = self; return p }
    func updateNSView(_ v: Pad, context: Context) { v.owner = self }
}
