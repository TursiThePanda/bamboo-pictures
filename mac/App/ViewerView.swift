import AppKit
import Combine
import SwiftUI

@MainActor
final class ViewerModel: ObservableObject {
    @Published var picture: Picture?
    @Published var index = 0
    @Published var count = 0
    @Published var details = false
}

@MainActor
protocol ViewerHost: AnyObject {
    /// The tile of a picture in the viewer's coordinates.
    func tileFrame(_ index: Int) -> CGRect
    func viewerChanged(_ index: Int?)
    /// Moves the panel and the tiles away or back, in step with the picture.
    func viewerMoves(open: Bool, duration: Double, timing: CAMediaTimingFunction)
    func viewerControls(shown: Bool)
}

/// One picture over the whole window. It grows from its tile and goes back into it.
@MainActor
final class ViewerView: NSView {
    let library: Library, thumbs: Thumbs
    let model = ViewerModel()
    weak var host: ViewerHost?
    private(set) var index: Int?
    private var pictureId = 0
    private let art = StillLayer()
    private let message = Tile.text(15, .regular, .end)
    private(set) var zoom = 1.0
    private(set) var shift = CGPoint.zero
    private(set) var bare = false       // controls hidden by a click
    private(set) var moving = false
    private var leaving = false
    private var ticket: Thumbs.Ticket?, ahead: [Thumbs.Ticket] = [], shownKey = ""
    private(set) var sharp = false      // the large picture is shown
    private var pressed: CGPoint?, before = CGPoint.zero, dragged = false
    private var swipe = 0.0, swiped = false
    private var bars: [NSView] = []
    private let strip = DragStrip()
    private var bag: Set<AnyCancellable> = []
    static let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)

    init(library: Library, thumbs: Thumbs) {
        self.library = library
        self.thumbs = thumbs
        super.init(frame: .zero)
        wantsLayer = true
        art.masksToBounds = true
        art.contentsGravity = .resizeAspectFill
        art.minificationFilter = .trilinear
        message.string = "This picture cannot be read"
        message.alignmentMode = .center
        layer!.addSublayer(art)
        layer!.addSublayer(message)
        isHidden = true
        addSubview(strip)
        bars = [Floating(ViewerTop(model: model, viewer: self)), Floating(ViewerBottom(model: model, library: library, viewer: self)), Floating(ViewerDetails(model: model))]
        for b in bars { b.alphaValue = 0; addSubview(b) }
        library.layoutChanged.sink { [weak self] in self?.follow() }.store(in: &bag)
        model.$details.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.showControls() }.store(in: &bag)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
#if TESTING
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
#endif
    override var mouseDownCanMoveWindow: Bool { false }
    var active: Bool { index != nil }
    private var duration: Double { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.01 : 0.28 }

    // MARK: Where the picture is

    private var fit: CGSize {
        let a = model.picture?.aspect ?? 1, h = min(bounds.height, bounds.width / a)
        return CGSize(width: h * a, height: h)
    }
    var pictureFrame: CGRect {
        let w = fit.width * zoom, h = fit.height * zoom
        return CGRect(x: (bounds.width - w) / 2 + shift.x, y: (bounds.height - h) / 2 + shift.y, width: w, height: h)
    }
    private func place(_ z: Double, _ s: CGPoint) {
        zoom = z
        let spareX = max(0, (fit.width * z - bounds.width) / 2), spareY = max(0, (fit.height * z - bounds.height) / 2)
        shift = CGPoint(x: min(spareX, max(-spareX, s.x)), y: min(spareY, max(-spareY, s.y)))
        art.frame = pictureFrame
        load()
        window?.invalidateCursorRects(for: self)
    }
    func zoom(by factor: Double, at p: CGPoint) {
        guard active, !moving else { return }
        let z = min(8, max(1, zoom * factor)), q = z / zoom, cx = p.x - bounds.midX, cy = p.y - bounds.midY
        place(z, CGPoint(x: cx - (cx - shift.x) * q, y: cy - (cy - shift.y) * q))
    }
    override func layout() {
        super.layout()
        if active && !moving { place(zoom, shift) }
        message.frame = CGRect(x: 0, y: bounds.midY - 10, width: bounds.width, height: 20)
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 10)
        let sizes = bars.map(\.fittingSize)
        let full = window?.styleMask.contains(.fullScreen) ?? false, left = full ? 16.0 : 84
        bars[0].frame = CGRect(x: left, y: 8, width: min(sizes[0].width, bounds.width - left - 16), height: sizes[0].height)
        bars[1].frame = CGRect(x: ((bounds.width - sizes[1].width) / 2).rounded(), y: bounds.height - 22 - sizes[1].height, width: sizes[1].width, height: sizes[1].height)
        bars[2].frame = CGRect(x: ((bounds.width - sizes[2].width) / 2).rounded(), y: bounds.height - 34 - sizes[1].height - sizes[2].height, width: sizes[2].width, height: sizes[2].height)
    }

    // MARK: Opening and closing

    private func start(_ i: Int) {
        guard let p = library.picture(i) else { return }
        index = i
        pictureId = p.id
        zoom = 1; shift = .zero
        model.picture = p; model.index = i; model.count = library.count
        shownKey = ""; sharp = false
        effectiveAppearance.performAsCurrentDrawingAppearance {
            message.foregroundColor = NSColor.secondaryLabelColor.cgColor
            art.backgroundColor = p.readable ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : nil
        }
        message.contentsScale = window?.backingScaleFactor ?? 2
        message.isHidden = p.readable
        art.contents = nil
        host?.viewerChanged(i)
        load()
        needsLayout = true
    }
    func open(_ i: Int) {
        guard !active, let host, library.picture(i) != nil else { return }
        let from = host.tileFrame(i)
        bare = false; leaving = false
        model.details = false
        isHidden = false
        moving = true
        start(i)
        window?.makeFirstResponder(self)
        move(from, pictureFrame, library.radius, 0, open: true) { [weak self] in
            guard let self else { return }
            self.load()     // the large picture waits for the end, so decoding cannot disturb the movement
            self.showControls()
        }
    }
    func close() {
        guard let i = index, let host, !leaving else { return }
        leaving = true
        model.details = false
        showControls()
        let from = art.presentation()?.frame ?? pictureFrame
        zoom = 1; shift = .zero
        host.viewerControls(shown: true)
        move(from, host.tileFrame(i), 0, library.radius, open: false) { [weak self] in self?.gone() }
    }
    private func gone() {
        index = nil
        leaving = false; moving = false
        ticket?.cancel(); ahead.forEach { $0.cancel() }; ahead = []
        art.removeAllAnimations()
        art.contents = nil
        shownKey = ""
        isHidden = true
        host?.viewerChanged(nil)
        host?.viewerControls(shown: true)
    }
    private var turn = 0
    private func move(_ from: CGRect, _ to: CGRect, _ r0: Double, _ r1: Double, open: Bool, done: @escaping () -> Void) {
        moving = true
        turn += 1
        let mine = turn, time = duration
        art.frame = to
        art.cornerRadius = r1
        art.removeAllAnimations()
        for (path, a, b) in [("position", NSValue(point: CGPoint(x: from.midX, y: from.midY)), NSValue(point: CGPoint(x: to.midX, y: to.midY))),
                             ("bounds.size", NSValue(size: from.size), NSValue(size: to.size)), ("cornerRadius", r0 as NSNumber, r1 as NSNumber)] as [(String, NSValue, NSValue)] {
            let x = CABasicAnimation(keyPath: path)
            x.fromValue = a; x.toValue = b
            x.duration = time
            x.timingFunction = Self.timing
            art.add(x, forKey: path)
        }
        host?.viewerMoves(open: open, duration: time, timing: Self.timing)
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.moving = false
            done()
        }
    }
    func step(_ n: Int) {
        guard let i = index, !leaving else { return }
        let next = max(0, min(library.count - 1, i + n))
        guard next != i else { return }
        if moving { turn += 1; moving = false; art.removeAllAnimations(); showControls() }
        start(next)
        art.cornerRadius = 0
        art.frame = pictureFrame
    }
    /// While pictures are being read the order changes: stay on the same picture.
    private func follow() {
        guard active else { return }
        guard let i = library.index(of: pictureId), let p = library.picture(i) else { turn += 1; host?.viewerMoves(open: false, duration: 0.01, timing: Self.timing); gone(); return }
        let moved = i != index
        index = i
        model.index = i; model.count = library.count
        if model.picture != p { model.picture = p }
        if moved { host?.viewerChanged(i) }
        needsLayout = true
    }

    // MARK: The picture

    private func load() {
        guard let p = model.picture, p.readable, active else { return }
        let scale = window?.backingScaleFactor ?? 2
        if art.contents == nil { art.contents = thumbs.cached(p, 1280) ?? thumbs.cached(p, 640) ?? thumbs.cached(p, 320) }
        let screen = Int((max(bounds.width, bounds.height) * scale / 512).rounded(.up)) * 512
        let pixels = zoom > 1.2 ? 8192 : max(1024, screen), key = "\(p.id)/\(p.modified)/\(pixels)"
        guard key != shownKey else { return }
        if let i = thumbs.cached(p, pixels, large: true) { put(i); shownKey = key; return }
        if moving { return }
        shownKey = key
        ticket?.cancel()
        ticket = thumbs.load(p, pixels, large: true) { [weak self] i in
            guard let self, self.shownKey == key else { return }
            if let i { self.put(i) } else if self.art.contents == nil { self.message.isHidden = false; self.art.backgroundColor = nil }
            self.prepare(screen)
        }
    }
    private func put(_ i: CGImage) { art.contents = i; art.backgroundColor = nil; sharp = true }
    /// The next and the previous picture are made ready.
    private func prepare(_ pixels: Int) {
        ahead.forEach { $0.cancel() }
        guard let i = index, zoom == 1 else { ahead = []; return }
        ahead = [i - 1, i + 1].compactMap { library.picture($0) }.filter { $0.readable && thumbs.cached($0, max(1024, pixels), large: true) == nil }
            .map { thumbs.load($0, max(1024, pixels), large: true) { _ in } }
    }

    // MARK: Controls

    var controls: Bool { active && !leaving && !bare && !moving }
    private func showControls() {
        needsLayout = true
        let on = controls
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.2
            bars[0].animator().alphaValue = on ? 1 : 0
            bars[1].animator().alphaValue = on ? 1 : 0
            bars[2].animator().alphaValue = on && model.details ? 1 : 0
        }
        if active && !leaving { host?.viewerControls(shown: !bare) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let v = super.hitTest(point) else { return nil }
        for b in bars where v.isDescendant(of: b) && (!controls || b === bars[2] && !model.details) { return self }
        return v
    }

    override func resetCursorRects() { if zoom > 1 { addCursorRect(bounds, cursor: .openHand) } }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        pressed = convert(e.locationInWindow, from: nil); before = shift; dragged = false
    }
    override func mouseDragged(with e: NSEvent) {
        guard let start = pressed, zoom > 1 else { return }
        let p = convert(e.locationInWindow, from: nil)
        if hypot(p.x - start.x, p.y - start.y) > 4 { dragged = true; NSCursor.closedHand.set() }
        if dragged { place(zoom, CGPoint(x: before.x + p.x - start.x, y: before.y + p.y - start.y)) }
    }
    override func mouseUp(with e: NSEvent) {
        defer { pressed = nil }
        guard pressed != nil, !moving else { return }
        if dragged { NSCursor.openHand.set(); return }
        if model.details { model.details = false } else { bare.toggle(); showControls() }
    }
    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if !e.hasPreciseScrollingDeltas { zoom(by: exp(max(-4, min(4, e.scrollingDeltaY)) * 0.12), at: p); return }
        if e.modifierFlags.contains(.command) { zoom(by: exp(e.scrollingDeltaY * 0.006), at: p); return }
        if zoom > 1 { place(zoom, CGPoint(x: shift.x + e.scrollingDeltaX, y: shift.y + e.scrollingDeltaY)); return }
        // Two fingers sideways: one picture for one movement.
        if e.phase == .began { swipe = 0; swiped = false }
        guard e.momentumPhase == [], !swiped else { return }
        swipe += e.scrollingDeltaX
        if abs(swipe) > 50 { swiped = true; step(swipe < 0 ? 1 : -1) }
    }
    override func magnify(with e: NSEvent) { zoom(by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }
    override func keyDown(with e: NSEvent) {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { super.keyDown(with: e); return }
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        switch e.specialKey {
        case .leftArrow: step(-1)
        case .rightArrow: step(1)
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "\u{1b}": if model.details { model.details = false } else { close() }
            case " ": step(1)
            case "s": library.star(index)
            case "i": toggleDetails()
            case "+", "=": zoom(by: 1.5, at: middle)
            case "-": zoom(by: 1 / 1.5, at: middle)
            case "0": place(1, .zero)
            default: super.keyDown(with: e)
            }
        }
    }
    func toggleDetails() { if bare { bare = false; showControls() }; model.details.toggle() }
}

/// A piece of SwiftUI as large as what is in it.
final class Floating: NSHostingView<AnyView> {
    init(_ v: some View) { 
        super.init(rootView: AnyView(v))
        sizingOptions = [.intrinsicContentSize]
        safeAreaRegions = []    // the window has no visible title bar to keep clear of
    }
    required init(rootView: AnyView) { super.init(rootView: rootView) }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func invalidateIntrinsicContentSize() { super.invalidateIntrinsicContentSize(); superview?.needsLayout = true }
}

struct RoundButton: View {
    let symbol: String, help: String
    var on = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36)
                .background(Circle().fill(.primary.opacity(on ? 0.16 : 0))).contentShape(Circle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

struct ViewerTop: View {
    @ObservedObject var model: ViewerModel
    let viewer: ViewerView
    var body: some View {
        HStack(spacing: 6) {
            RoundButton(symbol: "chevron.left", help: "Back to the pictures") { viewer.close() }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: model.picture?.name ?? "").font(.system(size: 13, weight: .semibold))
                Text(verbatim: model.picture?.shownFolder ?? "").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .lineLimit(1).truncationMode(.middle)
        }
        .padding(.leading, 5).padding(.trailing, 18).frame(height: 46)
        .glassEffect(.regular, in: Capsule())
    }
}

struct ViewerBottom: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var library: Library
    let viewer: ViewerView
    var body: some View {
        HStack(spacing: 4) {
            RoundButton(symbol: "chevron.left", help: "Previous") { viewer.step(-1) }.disabled(model.index == 0)
            RoundButton(symbol: "chevron.right", help: "Next") { viewer.step(1) }.disabled(model.index + 1 >= model.count)
            RoundButton(symbol: model.picture?.starred == true ? "star.fill" : "star", help: model.picture?.starred == true ? "Remove Star" : "Star") { library.star(viewer.index) }
            RoundButton(symbol: "info", help: "Details", on: model.details) { viewer.toggleDetails() }
            AlbumMenu(library: library, target: { viewer.index }).padding(.horizontal, 8)
        }
        .padding(5)
        .glassEffect(.regular, in: Capsule())
    }
}

struct ViewerDetails: View {
    @ObservedObject var model: ViewerModel
    private var rows: [(String, String)] {
        guard let p = model.picture else { return [] }
        let size = Int64(p.bytes).formatted(.byteCount(style: .file))
        return [("Name", p.name), ("Folder", p.shownFolder), (p.takenFromFile ? "File date" : "Taken", Grouping.dateTimeText(p.taken)),
                ("Size", p.readable ? "\(p.width) × \(p.height), \(size)" : size), ("Camera", p.camera)].filter { !$0.1.isEmpty }
    }
    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 8) {
            ForEach(rows, id: \.0) { r in
                GridRow {
                    Text(r.0).foregroundStyle(.secondary)
                    Text(verbatim: r.1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.system(size: 13)).padding(16).frame(width: 380)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
    }
}
