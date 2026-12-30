import AppKit
import CoreImage
import SwiftUI

/// The edits of the open picture while they are being made. Nothing is written before the end.
@MainActor
final class EditorModel: ObservableObject {
    enum Mode { case light, crop, cover }
    let picture: Picture, saved: Edits
    @Published private(set) var edits: Edits
    @Published var mode = Mode.light { didSet { if mode != oldValue { picking = false; before = false; chosen = nil; laid = nil; draw(); onShape?(true) } } }
    @Published var before = false { didSet { if before != oldValue { redraw(from: shape(before: oldValue)) } } }
    @Published private(set) var ready = false
    @Published private(set) var hdr = false     // the file has a part for bright screens, which edits do not have
    @Published var pixels = false               // how the next cover looks
    @Published var picked: Int?                 // a cover
    @Published var ratio = 0.0                  // of a crop, width to height; 0 = free
    @Published var picking = false { didSet { if picking != oldValue { onShape?(false) } } }        // the next click says what is grey
    @Published private(set) var histogram: [Int] = []       // see Drawing.histogram
    private(set) var size: CGSize               // of the original as it stands upright
    private var undone: [Edits] = [], done: [Edits] = [], start: Edits?
    private var chosen: Part?                   // the crop before it was straightened, so that turning the dial back gives it back
    private var source: CGImage?
    private let queue = DispatchQueue(label: "editor", qos: .userInteractive), turn = Turn()
    private final class Turn: @unchecked Sendable { private let l = NSLock(); private var n = 0; func next() -> Int { l.withLock { n += 1; return n } }; var now: Int { l.withLock { n } } }
    var onImage: ((CGImage) -> Void)?, onShape: ((_ moves: Bool) -> Void)?, onProblem: ((String) -> Void)?, onSay: ((String) -> Void)?

    init(_ p: Picture, _ e: Edits, reader: ImageReading, pixels: Int) {
        picture = p; saved = e; edits = e
        size = CGSize(width: p.width, height: p.height)      // known better in a moment, when it is cropped
        queue.async { [weak self] in
            let info = try? reader.properties(p.path)
            func number(_ k: String) -> Int { (info?[k] as? NSNumber)?.intValue ?? 0 }
            var w = number("PixelWidth"), h = number("PixelHeight")
            if number("Orientation") >= 5 { swap(&w, &h) }
            let full = CGSize(width: w, height: h), bright = number("bamboo.hdr") != 0
            // Enough of it that a small crop is not blurred.
            let image = w > 0 && h > 0 ? reader.original(p.path, pixels: min(max(w, h), max(pixels, min(6000, e.needed(pixels, full)))), deep: false) : nil
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                guard let image else { self.onProblem?(tr("%1 cannot be read now", p.name)); return }
                self.size = full; self.source = image; self.hdr = bright; self.ready = true
                self.draw(); self.onShape?(false)
            } }
        }
    }

    var changed: Bool { edits != saved }
    /// The size of what is shown now.
    var shown: CGSize { laid ?? shape(before: before) }
    private func shape(before: Bool) -> CGSize { before ? size : mode == .crop ? edits.turned(size) : edits.result(size) }
    /// The size of the picture that is still on the screen, while one of another shape is being drawn. The two change
    /// together, or the old picture would be pressed into the new shape for a moment.
    private var laid: CGSize?
    private func redraw(from old: CGSize) {
        if laid == nil, source != nil, shape(before: before) != old { laid = old }
        draw()
        if laid == nil { onShape?(false) }
    }

    private func draw() {
        guard let source else { return }
        let n = turn.next(), e = before ? Edits() : edits, whole = mode == .crop && !before, turn = turn, form = shape(before: before)
        queue.async { [weak self] in
            guard turn.now == n else { return }     // only the newest wish
            let i = Drawing.image(source, e, whole: whole)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                let waits = self.laid != nil
                if waits, self.shape(before: self.before) != form { return }      // a newer one of another shape is coming
                self.laid = nil
                if let i { self.onImage?(i) }
                if waits { self.onShape?(false) }
            } }
            guard let i else { return }
            let h = Drawing.histogram(i)
            DispatchQueue.main.async { MainActor.assumeIsolated { if turn.now == n { self?.histogram = h } } }
        }
    }

    // MARK: Changes

    /// A slider that is held changes the picture many times and is one step back.
    func begin() { if start == nil { start = edits } }
    func end() { if let s = start, s != edits { undone.append(s); done = [] }; start = nil }
    func change(_ work: (inout Edits) -> Void) {
        guard ready else { return }
        let old = edits, size = shape(before: before)
        work(&edits)
        guard edits != old else { return }
        if start == nil { undone.append(old); done = [] }
        if before { before = false }
        redraw(from: size)
    }
    var canUndo: Bool { !undone.isEmpty }
    var canRedo: Bool { !done.isEmpty }
    func undo() { guard let e = undone.popLast() else { return }; done.append(edits); put(e) }
    func redo() { guard let e = done.popLast() else { return }; undone.append(edits); put(e) }
    private func put(_ e: Edits) { let old = shape(before: before); edits = e; chosen = nil; picked = nil; redraw(from: old) }

    func turn(clockwise: Bool) { chosen = nil; if ratio != 0 { ratio = 1 / ratio }; change { $0.turn(clockwise: clockwise) } }
    func mirror() { chosen = nil; change { $0.mirror() } }
    func straighten(_ a: Double) {
        let from = chosen ?? edits.crop
        chosen = from
        change { $0.angle = a; $0.crop = Edits.fitted(from, a, $0.turned(size)) }
    }
    func crop(_ c: Part) { chosen = nil; change { $0.crop = c } }
    /// The largest crop of this shape around the middle of the present one.
    func setRatio(_ r: Double) {
        ratio = r
        guard r > 0 else { return }
        let t = edits.turned(size), c = edits.crop, shape = r * t.height / t.width       // in parts of the picture
        var w = max(c.w, c.h * shape), h = w / shape
        let k = min(1, 1 / w, 1 / h); w *= k; h *= k
        crop(Edits.fitted(Part(x: min(1 - w, max(0, c.midX - w / 2)), y: min(1 - h, max(0, c.midY - h / 2)), w: w, h: h), edits.angle, t))
    }
    func uncrop() { ratio = 0; chosen = nil; change { $0.crop = .whole; $0.angle = 0 } }
    func automatic() {
        guard let source else { return }
        let e = edits
        queue.async { [weak self] in
            let l = Edits.Look.proposed(Drawing.spread(source, e))
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self?.change { $0.look.exposure = l.exposure; $0.look.highlights = l.highlights; $0.look.shadows = l.shadows; $0.look.contrast = l.contrast; $0.look.saturation = l.saturation }
            } }
        }
    }
    /// A place that should be grey, 0 to 1 of what is shown.
    func grey(at p: CGPoint) {
        guard let source else { return }
        picking = false
        let e = edits
        queue.async { [weak self] in
            let c = Drawing.colour(source, e, at: p), b = Edits.Look.balance(c.0, c.1, c.2)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let b else { self?.onSay?(tr("That place is too dark or too bright to tell")); return }
                self?.change { $0.look.warmth = b.warmth; $0.look.tint = b.tint }
            } }
        }
    }
    func cover(_ c: Part) { if let p = edits.origin(c, size) { change { $0.covers.append(.init(part: p, pixels: pixels)) }; picked = edits.covers.count - 1 } }
    func uncover(_ i: Int?) { picked = nil; change { if let i, $0.covers.indices.contains(i) { $0.covers.remove(at: i) } else if i == nil { $0.covers = [] } } }
    /// Where the covers are seen.
    var covered: [CGRect] {
        edits.covers.map { c in
            let p = [(c.part.x, c.part.y), (c.part.x + c.part.w, c.part.y), (c.part.x, c.part.y + c.part.h), (c.part.x + c.part.w, c.part.y + c.part.h)].map { edits.seen(CGPoint(x: $0.0, y: $0.1), size) }
            let x = p.map(\.x), y = p.map(\.y)
            return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        }
    }
    func revert() { ratio = 0; picked = nil; change { $0 = Edits() } }
}

/// Lies on the picture in the editor: the frame of the crop, or the places that are covered.
@MainActor
final class EditorFrame: NSView {
    var editor: EditorModel? { didSet { needsDisplay = true } }
    var picture: CGRect = .zero { didSet { if picture != oldValue { needsDisplay = true; window?.invalidateCursorRects(for: self) } } }
    private enum Grip { case inside, edges(x: Int, y: Int), new }
    private var grip: Grip?, from = CGPoint.zero, was = Part.whole, drawn: CGRect?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
#if TESTING
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
#endif

    private func onScreen(_ c: Part) -> CGRect { CGRect(x: picture.minX + c.x * picture.width, y: picture.minY + c.y * picture.height, width: c.w * picture.width, height: c.h * picture.height) }
    private func part(_ p: CGPoint) -> CGPoint { CGPoint(x: min(1, max(0, (p.x - picture.minX) / picture.width)), y: min(1, max(0, (p.y - picture.minY) / picture.height))) }

    override func hitTest(_ point: NSPoint) -> NSView? { editor?.mode == .light && editor?.picking != true || isHidden ? nil : super.hitTest(point) }

    override func draw(_ dirty: NSRect) {
        guard let e = editor, !e.before, let c = NSGraphicsContext.current?.cgContext else { return }
        if e.mode == .crop {
            let r = onScreen(e.edits.crop)
            c.setFillColor(CGColor(gray: 0, alpha: 0.55))
            c.addRect(picture); c.addRect(r); c.fillPath(using: .evenOdd)
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.45)); c.setLineWidth(1)
            // Closer lines while the picture is being straightened would only be in the way: thirds are enough for that too.
            for n in [1.0, 2] {
                c.move(to: CGPoint(x: r.minX + r.width * n / 3, y: r.minY)); c.addLine(to: CGPoint(x: r.minX + r.width * n / 3, y: r.maxY))
                c.move(to: CGPoint(x: r.minX, y: r.minY + r.height * n / 3)); c.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * n / 3))
            }
            c.strokePath()
            c.setStrokeColor(.white); c.setLineWidth(1.5); c.stroke(r)
            c.setLineWidth(4); c.setLineCap(.round)
            let l = min(22, r.width / 3, r.height / 3)
            for (x, y, dx, dy) in [(r.minX, r.minY, l, l), (r.maxX, r.minY, -l, l), (r.minX, r.maxY, l, -l), (r.maxX, r.maxY, -l, -l)] {
                c.move(to: CGPoint(x: x + dx, y: y)); c.addLine(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x, y: y + dy))
            }
            c.strokePath()
        } else if e.mode == .cover {
            c.setLineWidth(1.5)
            for (n, k) in e.covered.enumerated() {
                let r = onScreen(Part(x: k.minX, y: k.minY, w: k.width, h: k.height)).intersection(picture)
                guard !r.isNull else { continue }
                c.setStrokeColor(n == e.picked ? Highlight.color.cgColor : CGColor(gray: 1, alpha: 0.7))
                c.setLineWidth(n == e.picked ? 3 : 1.5); c.stroke(r)
            }
            if let d = drawn { c.setFillColor(CGColor(gray: 0, alpha: 0.5)); c.fill(d); c.setStrokeColor(.white); c.setLineWidth(1.5); c.stroke(d) }
        }
    }

    private func grip(at p: CGPoint) -> Grip? {
        guard let e = editor else { return nil }
        if e.mode == .cover { return picture.insetBy(dx: -8, dy: -8).contains(p) ? .new : nil }
        let r = onScreen(e.edits.crop), near = 12.0
        guard r.insetBy(dx: -near, dy: -near).contains(p) else { return nil }
        let x = abs(p.x - r.minX) < near ? -1 : abs(p.x - r.maxX) < near ? 1 : 0, y = abs(p.y - r.minY) < near ? -1 : abs(p.y - r.maxY) < near ? 1 : 0
        return x == 0 && y == 0 ? .inside : .edges(x: x, y: y)
    }
    override func resetCursorRects() {
        guard let e = editor else { return }
        if e.picking { addCursorRect(picture, cursor: .crosshair); return }
        if e.mode == .cover { addCursorRect(picture, cursor: .crosshair) }
        guard e.mode == .crop else { return }
        let r = onScreen(e.edits.crop), n = 12.0
        addCursorRect(r.insetBy(dx: n, dy: n), cursor: .openHand)
        for (x, y, p) in [(-1.0, -1.0, NSCursor.FrameResizePosition.topLeft), (0, -1, .top), (1, -1, .topRight), (-1, 0, .left), (1, 0, .right), (-1, 1, .bottomLeft), (0, 1, .bottom), (1, 1, .bottomRight)] {
            addCursorRect(CGRect(x: x < 0 ? r.minX - n : x > 0 ? r.maxX - n : r.minX + n, y: y < 0 ? r.minY - n : y > 0 ? r.maxY - n : r.minY + n, width: x == 0 ? max(0, r.width - 2 * n) : 2 * n, height: y == 0 ? max(0, r.height - 2 * n) : 2 * n),
                          cursor: .frameResize(position: p, directions: .all))
        }
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(superview)
        guard let m = editor, m.ready else { return }
        from = convert(e.locationInWindow, from: nil)
        if m.picking { if picture.contains(from) { m.grey(at: part(from)) } else { m.picking = false }; return }
        was = m.edits.crop
        grip = grip(at: from)
        if m.mode == .crop, grip != nil { m.begin() }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let m = editor, let g = grip else { return }
        let p = convert(e.locationInWindow, from: nil)
        switch g {
        case .new:
            let a = part(from), b = part(p), c = Part(x: min(a.x, b.x), y: min(a.y, b.y), w: abs(a.x - b.x), h: abs(a.y - b.y))
            drawn = onScreen(c)
            needsDisplay = true
        case .inside:
            let dx = (p.x - from.x) / picture.width, dy = (p.y - from.y) / picture.height
            func at(_ k: Double, _ l: Double) -> Part { Part(x: min(1 - was.w, max(0, was.x + dx * k)), y: min(1 - was.h, max(0, was.y + dy * l)), w: was.w, h: was.h) }
            put(at(1, 1), or: { at($0, $0) })
        case .edges(let x, let y):
            let q = part(p), a = part(from), aim = CGPoint(x: q.x - a.x, y: q.y - a.y), start = was
            put(Self.pulled(start, x, y, aim.x, aim.y, ratio(m)), or: { Self.pulled(start, x, y, aim.x * $0, aim.y * $0, self.ratio(m)) })
        }
    }
    private func ratio(_ m: EditorModel) -> Double { let t = m.edits.turned(m.size); return m.ratio > 0 ? m.ratio * t.height / t.width : 0 }
    /// What reaches out of a straightened picture goes only as far as it is filled.
    private func put(_ c: Part, or less: (Double) -> Part) {
        guard let m = editor else { return }
        let t = m.edits.turned(m.size), a = m.edits.angle
        if Edits.filled(c, a, t) { m.crop(c); return }
        var low = 0.0, high = 1.0
        for _ in 0..<20 { let k = (low + high) / 2; if Edits.filled(less(k), a, t) { low = k } else { high = k } }
        m.crop(less(low))
    }
    /// One or two sides of a crop moved. `shape` is the width to the height in parts of the picture, 0 when it is free.
    static func pulled(_ c: Part, _ x: Int, _ y: Int, _ dx: Double, _ dy: Double, _ shape: Double) -> Part {
        let least = 0.03
        var x0 = c.x, x1 = c.x + c.w, y0 = c.y, y1 = c.y + c.h
        if x < 0 { x0 = min(x1 - least, max(0, x0 + dx)) } else if x > 0 { x1 = max(x0 + least, min(1, x1 + dx)) }
        if y < 0 { y0 = min(y1 - least, max(0, y0 + dy)) } else if y > 0 { y1 = max(y0 + least, min(1, y1 + dy)) }
        guard shape > 0 else { return Part(x: x0, y: y0, w: x1 - x0, h: y1 - y0) }
        // The side that was pulled further decides. The opposite corner stays, or the middle when only one side is held.
        var w = x == 0 ? (y1 - y0) * shape : y == 0 ? x1 - x0 : max(x1 - x0, (y1 - y0) * shape)
        let roomX = x < 0 ? c.x + c.w : x > 0 ? 1 - c.x : 2 * min(c.midX, 1 - c.midX), roomY = y < 0 ? c.y + c.h : y > 0 ? 1 - c.y : 2 * min(c.midY, 1 - c.midY)
        w = min(w, roomX, roomY * shape)
        let h = w / shape
        return Part(x: x < 0 ? c.x + c.w - w : x > 0 ? c.x : c.midX - w / 2, y: y < 0 ? c.y + c.h - h : y > 0 ? c.y : c.midY - h / 2, w: w, h: h)
    }
    override func mouseUp(with e: NSEvent) {
        defer { grip = nil; drawn = nil; needsDisplay = true; window?.invalidateCursorRects(for: self) }
        guard let m = editor, let g = grip else { return }
        if case .new = g {
            if let d = drawn, d.width > 6, d.height > 6 { let a = part(CGPoint(x: d.minX, y: d.minY)), b = part(CGPoint(x: d.maxX, y: d.maxY)); m.cover(Part(x: a.x, y: a.y, w: b.x - a.x, h: b.y - a.y)); return }
            let p = CGPoint(x: (from.x - picture.minX) / picture.width, y: (from.y - picture.minY) / picture.height)
            m.picked = m.covered.lastIndex { $0.contains(p) }
        } else { m.end() }
    }
}

// MARK: The panel

struct EditorPanel: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var library: Library
    let done: () -> Void, export: () -> Void
    @State private var naming = false
    @State private var name = ""
    @AppStorage("editorCurve") private var curveOpen = false
    @AppStorage("editorShades") private var shadesOpen = false
    @AppStorage("editorDetail") private var detailOpen = true
    @State private var channel = CurveChannel.all
    @State private var shade = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.picture.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(tr("The original stays as it is.")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                tool("crop", tr("Crop and Straighten"), on: model.mode == .crop) { model.mode = model.mode == .crop ? .light : .crop }
                tool("rotate.left", tr("Rotate Left")) { model.turn(clockwise: false) }
                tool("rotate.right", tr("Rotate Right")) { model.turn(clockwise: true) }
                tool("arrow.left.and.right.righttriangle.left.righttriangle.right", tr("Flip")) { model.mirror() }
                tool("rectangle.dashed", tr("Redact"), on: model.mode == .cover) { model.mode = model.mode == .cover ? .light : .cover }
            }
            ScrollView {
                Group {
                    switch model.mode {
                    case .light: light
                    case .crop: crop
                    case .cover: cover
                    }
                }
                .padding(.trailing, 8)
            }
            .scrollBounceBehavior(.basedOnSize).padding(.trailing, -8)
            if model.hdr { note(tr("This picture contains HDR. The edited picture is shown and exported without it.")) }
            HStack(spacing: 6) {
                wide(tr("Before"), on: model.before) { model.before.toggle() }.disabled(model.edits.nothing)
                wide(tr("Revert")) { model.revert() }.disabled(model.edits.nothing)
            }
            HStack(spacing: 6) {
                wide(tr("Export…"), action: export)
                Button(action: done) { Text(tr("Done")).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).highlighted()
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
        .disabled(!model.ready)
        .alert(tr("Save as Preset"), isPresented: $naming) {
            TextField(tr("Name"), text: $name)
            Button(tr("Save")) { library.keepLook(name, model.edits.look) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(tr("Cancel"), role: .cancel) {}
        }
    }
    private func note(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func tool(_ symbol: String, _ help: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? AnyShapeStyle(Color(nsColor: Highlight.color)) : AnyShapeStyle(.primary.opacity(0.1)))).foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
    private func wide(_ t: String, symbol: String? = nil, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 6) { if let symbol { Image(systemName: symbol) }; Text(t).lineLimit(1) }.font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large).tint(on ? Color(nsColor: Highlight.color) : nil)
    }

    private var light: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                wide(tr("Auto")) { model.automatic() }
                Menu(tr("Presets")) {
                    ForEach(library.settings.looks, id: \.name) { l in Button(l.name) { model.change { $0.look = l.look } } }
                    if !library.settings.looks.isEmpty { Divider() }
                    Button(tr("Save as Preset…")) { name = ""; naming = true }.disabled(model.edits.look.isPlain)
                    if !library.settings.looks.isEmpty { Menu(tr("Delete Preset")) { ForEach(library.settings.looks, id: \.name) { l in Button(l.name) { library.dropLook(l.name) } } } }
                    Divider()
                    Button(tr("Copy Light and Colour")) { library.copiedLook = model.edits.look }
                    Button(tr("Paste Light and Colour")) { if let l = library.copiedLook { model.change { $0.look = l } } }.disabled(library.copiedLook == nil)
                }
                .menuStyle(.button).buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity)
            }
            if !model.histogram.isEmpty { HistogramView(counts: model.histogram).frame(height: 64).padding(.top, 2) }
            head(tr("Lighting"))
            slider(tr("Exposure"), \.exposure, -3...3, 0.05)
            slider(tr("Highlights"), \.highlights)
            slider(tr("Shadows"), \.shadows)
            slider(tr("Contrast"), \.contrast)
            head(tr("Colour"))
            wide(model.picking ? tr("Click a neutral grey area") : tr("Pick White Balance"), symbol: "eyedropper", on: model.picking) { model.picking.toggle() }.help(tr("Click on something that should be grey or white. Warmth and tint follow it."))
            slider(tr("Warmth"), \.warmth, balance(model.edits.look.warmth))
            slider(tr("Tint"), \.tint, balance(model.edits.look.tint))
            slider(tr("Saturation"), \.saturation)
            slider(tr("Vibrance"), \.vibrance)
            fold(tr("Curve"), $curveOpen, used: model.edits.look.curves != .init()) { curve }
            fold(tr("Colour Mixer"), $shadesOpen, used: model.edits.look.mono || !model.edits.look.shades.isEmpty) { shades }
            fold(tr("Detail and Effects"), $detailOpen, used: [\Edits.Look.sharpness, \.clarity, \.dehaze, \.noise, \.vignette].contains { model.edits.look[keyPath: $0] != 0 }) {
                slider(tr("Sharpness"), \.sharpness, 0...100)
                slider(tr("Clarity"), \.clarity)
                slider(tr("Dehaze"), \.dehaze)
                slider(tr("Noise Reduction"), \.noise, 0...100)
                slider(tr("Vignette"), \.vignette)
            }
        }
    }
    /// The slider gets longer when a click on grey went further than it.
    private func balance(_ v: Double) -> ClosedRange<Double> { abs(v) > 100 ? -200...200 : -100...100 }
    /// A part that can be closed. The dot tells that something in it is set.
    private func fold<C: View>(_ t: String, _ open: Binding<Bool>, used: Bool, @ViewBuilder _ inside: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { open.wrappedValue.toggle() } label: {
                HStack(spacing: 6) {
                    Text(t).font(.system(size: 13, weight: .semibold))
                    if used { Circle().fill(Color(nsColor: Highlight.color)).frame(width: 6, height: 6) }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open.wrappedValue ? 90 : 0))
                }
                .frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(open.wrappedValue ? tr("Expanded") : tr("Collapsed"))
            if open.wrappedValue { inside() }
        }
        .padding(.top, 2)
    }
    private var curve: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $channel) { ForEach(CurveChannel.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden().buttonSizing(.flexible).highlighted()
            CurveView(model: model, channel: channel).aspectRatio(1.25, contentMode: .fit)
            note(tr("Click on the line to add a point. A double click takes it away."))
            wide(tr("Reset Curve")) { model.change { $0.look.curves[keyPath: channel.key] = [] } }.disabled(model.edits.look.curves[keyPath: channel.key].isEmpty)
        }
    }
    private var shades: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: Binding(get: { model.edits.look.mono }, set: { v in model.change { $0.look.mono = v } })) { Text(tr("Black and White")).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.mini).highlighted()
            HStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { i in
                    Button { shade = i } label: {
                        Circle().fill(Self.colour(i)).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1))
                            .padding(3).overlay(Circle().strokeBorder(.primary, lineWidth: i == shade ? 2 : 0))
                            .overlay(alignment: .bottom) { if model.edits.look.shades.indices.contains(i) && model.edits.look.shades[i] != .init() { Circle().fill(.primary).frame(width: 4, height: 4).offset(y: 6) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).frame(maxWidth: .infinity).help(Self.names[i]).accessibilityLabel(Self.names[i]).accessibilityAddTraits(i == shade ? .isSelected : [])
                }
            }
            .padding(.bottom, 5)
            if !model.edits.look.mono { shadeDial(tr("Hue"), \.hue); shadeDial(tr("Saturation"), \.saturation) }
            shadeDial(tr("Lightness"), \.lightness)
        }
    }
    private func shadeDial(_ title: String, _ key: WritableKeyPath<Edits.Look.Shade, Double>) -> some View {
        let s = model.edits.look.shades, v = s.indices.contains(shade) ? s[shade][keyPath: key] : 0, i = shade
        return Dial(title: title, value: v, text: v == 0 ? "0" : String(format: "%+.0f", v), range: -100...100, step: 1, begin: model.begin, end: model.end) { n in
            model.change {
                var all = $0.look.shades.count == 8 ? $0.look.shades : [Edits.Look.Shade](repeating: .init(), count: 8)
                all[i][keyPath: key] = n
                $0.look.shades = all.allSatisfy { $0 == .init() } ? [] : all
            }
        }
    }
    static var names: [String] { [tr("Red"), tr("Orange"), tr("Yellow"), tr("Green"), tr("Aqua"), tr("Blue"), tr("Purple"), tr("Pink")] }
    static func colour(_ i: Int) -> Color { [Color(red: 0.88, green: 0.22, blue: 0.2), Color(red: 0.93, green: 0.52, blue: 0.16), Color(red: 0.92, green: 0.8, blue: 0.2), Color(red: 0.3, green: 0.7, blue: 0.27), Color(red: 0.2, green: 0.74, blue: 0.75), Color(red: 0.2, green: 0.5, blue: 0.92), Color(red: 0.56, green: 0.36, blue: 0.88), Color(red: 0.9, green: 0.36, blue: 0.68)][i] }
    private func head(_ t: String) -> some View { Text(t).font(.system(size: 13, weight: .semibold)).padding(.top, 4) }
    private func slider(_ title: String, _ key: WritableKeyPath<Edits.Look, Double>, _ range: ClosedRange<Double> = -100...100, _ step: Double = 1) -> some View {
        let v = model.edits.look[keyPath: key]
        return Dial(title: title, value: v, text: v == 0 ? "0" : step < 1 ? String(format: "%+.2f", v) : String(format: "%+.0f", v), range: range, step: step, begin: model.begin, end: model.end) { n in model.change { $0.look[keyPath: key] = n } }
    }

    /// The names of the shapes. The picture's own is moved by a hair when it is one of the others, so that each has its own value.
    static func shapes(_ own: Double) -> [(name: String, ratio: Double)] {
        let pairs = [(1.0, 1.0), (3, 2), (4, 3), (5, 4), (16, 9)]
        let known = (pairs + pairs.dropFirst().map { ($0.1, $0.0) }).map { (name: "\(Int($0.0)) : \(Int($0.1))", ratio: $0.0 / $0.1) }
        return known + [(tr("Original"), known.contains { same($0.ratio, own) } ? own * 1.00002 : own)]
    }
    static func same(_ a: Double, _ b: Double) -> Bool { abs(a / b - 1) < 1e-6 }
    private var crop: some View {
        let t = model.edits.turned(model.size), shapes = Self.shapes(t.width / max(1, t.height))
        return VStack(alignment: .leading, spacing: 12) {
            Dial(title: tr("Straighten"), value: model.edits.angle, text: model.edits.angle == 0 ? "0°" : String(format: "%+.1f°", model.edits.angle), range: -45...45, step: 0.1, begin: model.begin, end: model.end) { model.straighten($0) }
            head(tr("Aspect Ratio"))
            Picker("", selection: Binding(get: { shapes.first { Self.same($0.ratio, model.ratio) }?.ratio ?? 0 }, set: { model.setRatio($0) })) {
                Text(tr("Free")).tag(0.0)
                if let own = shapes.last { Text(own.name).tag(own.ratio) }
                ForEach(shapes.dropLast(), id: \.ratio) { Text(verbatim: $0.name).tag($0.ratio) }
            }
            .labelsHidden().controlSize(.large).buttonSizing(.flexible)
            wide(tr("Whole Picture")) { model.uncrop() }.disabled(model.edits.crop == .whole && model.edits.angle == 0)
        }
    }
    private var cover: some View {
        VStack(alignment: .leading, spacing: 12) {
            note(tr("Draw over a face, a plate or a text that nobody should see."))
            Picker("", selection: Binding(get: { model.picked.flatMap { model.edits.covers.indices.contains($0) ? model.edits.covers[$0].pixels : nil } ?? model.pixels },
                                          set: { v in model.pixels = v; if let i = model.picked { model.change { if $0.covers.indices.contains(i) { $0.covers[i].pixels = v } } } })) {
                Text(tr("Black")).tag(false); Text(tr("Pixelate")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large).buttonSizing(.flexible).highlighted()
            note(tr("Black is safer for text and plates."))
            wide(tr("Remove Redaction")) { model.uncover(model.picked) }.disabled(model.picked == nil)
            wide(tr("Remove All Redactions")) { model.uncover(nil) }.disabled(model.edits.covers.isEmpty)
        }
    }
}

/// A slider with its name and value above. A double click on the name puts it back to nothing.
private struct Dial: View {
    let title: String, value: Double, text: String, range: ClosedRange<Double>, step: Double
    let begin: () -> Void, end: () -> Void, set: (Double) -> Void
    var body: some View {
        VStack(spacing: 1) {
            HStack { Text(title); Spacer(); Text(verbatim: text).foregroundStyle(.secondary).monospacedDigit() }
                .font(.system(size: 13)).contentShape(Rectangle()).onTapGesture(count: 2) { set(0) }.help(tr("A double click puts it back"))
            // The colour begins at nothing, in the middle for most.
            Slider(value: Binding(get: { value }, set: { v in
                let n = (v / step).rounded() * step
                set(abs(n) < (range.upperBound - range.lowerBound) * 0.012 ? 0 : n)      // rests at nothing
            }), in: range, neutralValue: 0) { Text(title) } currentValueLabel: { Text(text) } onEditingChanged: { $0 ? begin() : end() }
                .controlSize(.small).labelsHidden().accessibilityLabel(title).highlighted()
        }
    }
}
