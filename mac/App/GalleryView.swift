import AppKit
import Combine

@MainActor
protocol GalleryHost: AnyObject {
    func openPicture(_ index: Int)
    func menu(for index: Int) -> NSMenu
    func escape()
    func trash(_ index: Int?)
    func copyPictures()
    func undoTrash()
}
/// What a key or a menu of the window works on. Never a picture that nobody pointed at.
enum Pointed: Equatable { case nothing, selection, one(Int) }

/// Gives the files to another app, always as copies.
@MainActor
final class PictureDrag: NSObject, NSDraggingSource {
    static let shared = PictureDrag()
#if TESTING
    var asked: (([URL]) -> Void)?
#endif
    func start(_ pictures: [Picture], from view: NSView, _ e: NSEvent, thumbs: Thumbs) {
        guard !pictures.isEmpty else { return }
#if TESTING
        if let asked { asked(pictures.map(\.url)); return }
#endif
        let at = view.convert(e.locationInWindow, from: nil)
        let items = pictures.enumerated().map { n, p in
            let item = NSDraggingItem(pasteboardWriter: p.url as NSURL), k = 140 / max(p.aspect, 1), size = CGSize(width: k * p.aspect, height: k)
            let image = n < 12 ? [1280, 640, 320].lazy.compactMap { thumbs.cached(p, $0) }.first : nil
            item.setDraggingFrame(CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), contents: image.map { NSImage(cgImage: $0, size: size) })
            return item
        }
        view.beginDraggingSession(with: items, event: e, source: self).draggingFormation = .pile
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .outsideApplication ? .copy : [] }
    func ignoreModifierKeys(for s: NSDraggingSession) -> Bool { true }
}

/// The tiles inside a scroll view: all pictures, or the row of small ones under the film strip.
@MainActor
final class TileCanvas: NSView {
    unowned let gallery: GalleryView
    let strip: Bool
    private var tiles: [Int: Tile] = [:], spare: [Tile] = [], titles: [(CATextLayer, CATextLayer)] = []
    private var hot: Int?, pressed: Int?, pressedAt = CGPoint.zero
    private var lib: Library { gallery.library }

    init(_ g: GalleryView, strip: Bool) {
        gallery = g
        self.strip = strip
        super.init(frame: .zero)
        wantsLayer = true
        layer = StillLayer()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { !strip }
    override var mouseDownCanMoveWindow: Bool { false }
#if TESTING
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }     // the window of the test is never the key window
#endif
    override func viewDidChangeEffectiveAppearance() { refresh() }
    override func viewDidChangeBackingProperties() { refresh() }

    var active: Bool { (lib.mode == .film) == strip }
#if TESTING
    var drawn: Int { tiles.values.filter { $0.drawn }.count }
#endif

    /// Brings the tiles in line with the library and the part that is seen.
    func refresh() {
        guard let window, active else { clear(); return }
        // Not visibleRect: that is empty while the viewer covers the tiles, and they have to be there when it closes.
        let l = lib.layout, seen = (enclosingScrollView?.documentVisibleRect ?? .zero).intersection(bounds), scale = window.backingScaleFactor
        let from = strip ? seen.minX : seen.minY, to = strip ? seen.maxX : seen.maxY
        let need = seen.isEmpty ? 0..<0 : l.visible(from - 300, to + 300).clamped(to: 0..<lib.count)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (i, t) in tiles where !need.contains(i) { t.clear(); spare.append(t); tiles[i] = nil }
            for i in need {
                guard let p = lib.picture(i) else { continue }
                let t: Tile
                if let old = tiles[i] { t = old } else {
                    t = spare.popLast() ?? Tile()
                    if t.layer.superlayer == nil { layer!.addSublayer(t.layer) }
                    t.onFailure = { [weak self] in self?.refresh() }
                    tiles[i] = t
                }
                var f = l.rects[i]
                if strip { f.origin.y += 4 }
                t.show(i, p, frame: f, look: .init(kind: strip ? .strip : lib.mode == .list ? .line : .tile, radius: lib.radius, marked: !strip && lib.isSelected(i), hot: hot == i,
                                                   cursor: !strip && gallery.keys && gallery.current == i, current: gallery.current == i, ghost: !strip && gallery.opened == i, scale: scale, moment: lib.moment(p)), thumbs: gallery.thumbs)
            }
            showTitles(from, to, scale)
        }
    }
    private func clear() { for t in tiles.values { t.clear(); spare.append(t) }; tiles = [:]; hot = nil; titles.forEach { $0.0.isHidden = true; $0.1.isHidden = true } }

    private func showTitles(_ from: Double, _ to: Double, _ scale: Double) {
        let h = lib.input.grouped ? lib.layout.headings : []
        var used = 0
        if !h.isEmpty {
            var i = lib.layout.headingAt(from - 40)
            while i < h.count && h[i].pos <= to {
                if used == titles.count {
                    let a = Tile.text(strip ? 12 : 15, strip ? .regular : .semibold, .end), b = Tile.text(12, .regular, .end)
                    layer!.addSublayer(a); layer!.addSublayer(b)
                    titles.append((a, b))
                }
                let (a, b) = titles[used], text = lib.headingTitle(h[i])
                a.isHidden = false; b.isHidden = strip
                a.string = text; a.contentsScale = scale; b.contentsScale = scale
                a.foregroundColor = (strip ? NSColor.secondaryLabelColor : NSColor.labelColor).cgColor
                b.foregroundColor = NSColor.secondaryLabelColor.cgColor
                if strip {
                    a.frame = CGRect(x: h[i].pos, y: 2, width: max(30, (i + 1 < h.count ? h[i + 1].pos : lib.layout.length) - h[i].pos - 10), height: 16)
                } else {
                    let x = max(16, lib.margin), w = ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold)]).width) + 2
                    a.frame = CGRect(x: x, y: h[i].pos, width: w, height: 20)
                    b.string = h[i].count == 1 ? "1 picture" : "\(h[i].count) pictures"
                    b.frame = CGRect(x: x + w + 10, y: h[i].pos + 3, width: 160, height: 17)
                }
                used += 1
                i += 1
            }
        }
        for t in titles[used...] { t.0.isHidden = true; t.1.isHidden = true }
    }

    // MARK: Mouse

    func index(at p: CGPoint) -> Int? { lib.layout.index(at: strip ? CGPoint(x: p.x, y: p.y - 4) : p) }
    private func setHot(_ i: Int?) { if hot != i { hot = i; refresh() } }
    func findHot() {
        guard let window, window.isKeyWindow, active else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHot(visibleRect.contains(p) && !gallery.busy ? index(at: p) : nil)
    }
    override func mouseMoved(with e: NSEvent) { if !gallery.busy { setHot(index(at: convert(e.locationInWindow, from: nil))) } }
    override func mouseExited(with e: NSEvent) { setHot(nil) }
    override func mouseDown(with e: NSEvent) {
        gallery.takeKeys()
        pressedAt = convert(e.locationInWindow, from: nil)
        pressed = index(at: pressedAt)
    }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let i = pressed, hypot(p.x - pressedAt.x, p.y - pressedAt.y) > 5 else { return }
        pressed = nil
        gallery.drag(i, from: self, e)
    }
    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let i = pressed, index(at: p) == i else { pressed = nil; return }
        pressed = nil
        if strip { gallery.show(i); return }
        let m = e.modifierFlags
        let onCircle = tiles[i].map { $0.circleFrame(lib.mode == .list).insetBy(dx: -6, dy: -6).contains(CGPoint(x: p.x - $0.frame.minX, y: p.y - $0.frame.minY)) } ?? false
        if m.contains(.shift) || m.contains(.command) || onCircle { gallery.choose(i, range: m.contains(.shift)) } else { gallery.touch(i) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        index(at: convert(e.locationInWindow, from: nil)).flatMap { gallery.host?.menu(for: $0) }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityChildren() -> [Any]? {
        tiles.keys.sorted().compactMap { i in
            guard let p = lib.picture(i), let t = tiles[i], let window else { return nil }
            let e = TileElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(p.starred ? "\(p.name), starred" : p.name)
            e.setAccessibilityHelp(p.shownFolder)
            e.setAccessibilitySelected(lib.isSelected(i))
            e.setAccessibilityParent(self)
            e.setAccessibilityFrame(window.convertToScreen(convert(t.frame, to: nil)))
            e.press = { [weak self] in self?.gallery.touch(i) }
            return e
        }
    }
}

final class TileElement: NSAccessibilityElement {
    var press: (@MainActor () -> Void)?
    override func accessibilityPerformPress() -> Bool {
        let run = press
        MainActor.assumeIsolated { run?() }
        return true
    }
}

/// Everything right of the panel: tiles, squares and list in one scroll view, or the film strip.
@MainActor
final class GalleryView: NSView {
    let library: Library
    let thumbs: Thumbs
    weak var host: GalleryHost?
    private(set) var canvas: TileCanvas!, stripCanvas: TileCanvas!
    let pane = GalleryScroll(), strip = GalleryScroll()
    private let big = StillLayer()
    private let bigHolder = Holder()
    private var bigTicket: Thumbs.Ticket?, bigKey = ""
    private(set) var current = 0        // of the film strip and of the arrow keys
    private(set) var keys = false       // show the cursor only while the keyboard is used
    var opened: Int? { didSet { if opened != oldValue { refresh() } } }    // open in the viewer, which draws it
    var busy = false                    // the viewer is over the tiles
    private var bag: Set<AnyCancellable> = []

    init(library: Library, thumbs: Thumbs) {
        self.library = library
        self.thumbs = thumbs
        super.init(frame: .zero)
        wantsLayer = true
        canvas = TileCanvas(self, strip: false)
        stripCanvas = TileCanvas(self, strip: true)
        for (s, c) in [(pane, canvas!), (strip, stripCanvas!)] {
            s.documentView = c
            s.gallery = self
            s.drawsBackground = false
            s.automaticallyAdjustsContentInsets = false
            s.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: s.contentView)
        }
        pane.hasVerticalScroller = true
        pane.verticalLineScroll = 48        // for a mouse wheel; a trackpad gives its own distance
        strip.hasHorizontalScroller = true
        strip.sideways = true
        bigHolder.wantsLayer = true
        big.masksToBounds = true
        big.contentsGravity = .resizeAspectFill
        bigHolder.layer!.addSublayer(big)
        [pane, bigHolder, strip].forEach(addSubview)
        library.layoutChanged.sink { [weak self] in self?.laidOut() }.store(in: &bag)
        library.scopeChanged.sink { [weak self] in self?.toStart() }.store(in: &bag)
        library.$selection.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        NotificationCenter.default.addObserver(self, selector: #selector(colours), name: NSColor.systemColorsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private var film: Bool { library.mode == .film }

    @objc private func scrolled() { canvas.findHot(); refresh() }
    @objc private func colours() { refresh() }
    func refresh() { canvas.refresh(); stripCanvas.refresh(); showBig() }

    override func layout() {
        super.layout()
        if pane.frame != bounds {
            keepingPlace { pane.frame = bounds; library.setPaneWidth(bounds.width) }
        }
        fit()
    }

    /// The tile at the top stays there while sizes change.
    private var holding = false
    func keepingPlace(at point: CGPoint? = nil, _ change: () -> Void) {
        let clip = pane.contentView.bounds
        let p = point ?? CGPoint(x: clip.minX + 40, y: clip.minY)
        let i = clip.minY <= 0 && point == nil || film ? nil : library.layout.index(at: p) ?? library.layout.visible(p.y, p.y + 60).first
        let before = i.map { library.layout.rects[$0] }
        holding = true
        change()
        holding = false
        fit()
        if let i, let before, library.layout.rects.indices.contains(i) {
            let after = library.layout.rects[i], part = min(1, max(0, (p.y - before.minY) / max(1, before.height)))
            scroll(to: after.minY + after.height * part - (p.y - clip.minY))
        }
        refresh()
    }
    private func scroll(to y: Double) {
        pane.contentView.scroll(to: CGPoint(x: 0, y: max(0, min(y, canvas.frame.height - pane.contentView.bounds.height))))
        pane.reflectScrolledClipView(pane.contentView)
    }
    private func scrollStrip(to x: Double, animated: Bool) {
        let p = CGPoint(x: max(0, min(x, stripCanvas.frame.width - strip.contentView.bounds.width)), y: 0)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; strip.contentView.animator().setBoundsOrigin(p) }
        } else { strip.contentView.scroll(to: p) }
        strip.reflectScrolledClipView(strip.contentView)
    }

    private var bigRoom: CGRect {
        let m = library.margin
        return CGRect(x: m, y: m, width: max(1, bounds.width - 2 * m), height: max(1, bounds.height - 2 * m - 116 - (library.input.grouped ? 20 : 0)))
    }
    private func fit() {
        pane.isHidden = film
        strip.isHidden = !film || library.count == 0
        bigHolder.isHidden = strip.isHidden
        if film {
            let m = library.margin, h = library.input.grouped ? 116.0 : 96
            strip.frame = CGRect(x: m, y: bounds.height - m - h, width: bounds.width - 2 * m, height: h)
            bigHolder.frame = bigRoom
            stripCanvas.setFrameSize(CGSize(width: max(strip.contentSize.width, library.layout.length), height: h))
        } else {
            canvas.setFrameSize(CGSize(width: bounds.width, height: max(pane.contentSize.height, library.layout.length)))
        }
    }
    private func laidOut() {
        if current >= library.count { current = max(0, library.count - 1) }
        if holding { return }
        let changed = strip.isHidden == film
        fit()
        if changed { reveal(current, centre: true) }
        refresh()
        canvas.findHot()
    }
    private func toStart() { current = 0; scroll(to: 0); scrollStrip(to: 0, animated: false); refresh() }

    // MARK: The large picture of the film strip

    private var bigFrame: CGRect {
        guard let p = library.picture(current) else { return .zero }
        let r = bigHolder.bounds, h = min(r.height, r.width / p.aspect), w = h * p.aspect
        return CGRect(x: (r.width - w) / 2, y: (r.height - h) / 2, width: w, height: h)
    }
    private func showBig() {
        guard film, let window, let p = library.picture(current) else { bigTicket?.cancel(); bigKey = ""; big.contents = nil; return }
        big.frame = bigFrame
        big.cornerRadius = library.radius
        big.opacity = opened == current ? 0 : 1
        let pixels = Int((max(big.frame.width, big.frame.height) * window.backingScaleFactor / 256).rounded(.up)) * 256, key = "\(p.id)/\(p.modified)/\(pixels)"
        guard key != bigKey, p.readable else { if !p.readable { big.contents = nil; bigKey = key }; return }
        let same = bigKey.hasPrefix("\(p.id)/\(p.modified)/")
        bigKey = key
        bigTicket?.cancel()
        if let i = thumbs.cached(p, pixels, large: true) { big.contents = i; return }
        if !same { big.contents = thumbs.cached(p, 1280) ?? thumbs.cached(p, 640) ?? thumbs.cached(p, 320) }
        bigTicket = thumbs.load(p, pixels, large: true) { [weak self] i in if let self, let i, self.bigKey == key { self.big.contents = i } }
    }

    // MARK: Doing

    func takeKeys() { window?.makeFirstResponder(canvas); if keys { keys = false; refresh() } }
    func choose(_ i: Int, range: Bool) { current = i; library.toggle(i, range: range) }
    func show(_ i: Int) { current = i; reveal(i, centre: true); refresh() }
    func touch(_ i: Int) {
        current = i
        if !library.selection.isEmpty && !film { library.toggle(i, range: false) } else { host?.openPicture(i) }
    }
    func setCurrent(_ i: Int) { current = i }
    var pointed: Pointed { !library.selection.isEmpty ? .selection : library.count > 0 && (keys || film) ? .one(current) : .nothing }
    /// A selected picture takes the whole selection with it.
    func drag(_ i: Int, from view: NSView, _ e: NSEvent) { PictureDrag.shared.start(library.pictures(library.isSelected(i) ? nil : i), from: view, e, thumbs: thumbs) }

    func reveal(_ i: Int, centre: Bool) {
        guard library.layout.rects.indices.contains(i) else { return }
        let r = library.layout.rects[i]
        if film { scrollStrip(to: r.midX - strip.contentView.bounds.width / 2, animated: !busy); return }
        let c = pane.contentView.bounds, m = library.margin
        if centre { if r.minY < c.minY || r.maxY > c.maxY { scroll(to: r.midY - c.height / 2) } }
        else if r.minY - m < c.minY { scroll(to: r.minY - m) }
        else if r.maxY + m > c.maxY { scroll(to: r.maxY + m - c.height) }
    }

    /// Where the picture is drawn, in this view. The tile is brought into view first.
    func frameOf(_ i: Int) -> CGRect {
        current = i
        reveal(i, centre: true)
        if film { showBig(); return bigFrame.offsetBy(dx: bigHolder.frame.minX, dy: bigHolder.frame.minY) }
        guard library.layout.rects.indices.contains(i) else { return .zero }
        var r = library.layout.rects[i]
        if library.mode == .list { r = Tile.linePicture(r) }
        return r.offsetBy(dx: 0, dy: -pane.contentView.bounds.minY)
    }

    func resizeTiles(_ factor: Double, at p: CGPoint) {
        guard !film, library.count > 0 else { return }
        // The picture under the pointer stays under it.
        keepingPlace(at: canvas.convert(p, from: self)) {
            if library.mode == .list { library.setRowSize(library.input.row * factor) } else { library.setTileSize(library.input.size * factor) }
        }
    }
    func setGap(_ g: Double) { keepingPlace { library.setGap(g) } }

    private var bigPressed: CGPoint?
    override func mouseDown(with e: NSEvent) { bigPressed = film && bigFrame.contains(bigHolder.convert(e.locationInWindow, from: nil)) ? e.locationInWindow : nil }
    override func mouseDragged(with e: NSEvent) {
        guard let p = bigPressed, hypot(e.locationInWindow.x - p.x, e.locationInWindow.y - p.y) > 5 else { return }
        bigPressed = nil
        drag(current, from: self, e)
    }
    override func mouseUp(with e: NSEvent) {
        guard bigPressed != nil else { return }
        bigPressed = nil
        if film, bigFrame.contains(bigHolder.convert(e.locationInWindow, from: nil)) { takeKeys(); host?.openPicture(current) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        film && library.count > 0 && bigFrame.contains(bigHolder.convert(e.locationInWindow, from: nil)) ? host?.menu(for: current) : nil
    }
    override func magnify(with e: NSEvent) { resizeTiles(1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }

    func move(_ dx: Int, _ dy: Int, select: Bool) {
        guard library.count > 0 else { return }
        if keys || film { current = library.layout.neighbour(current, dx, dy) }
        keys = true
        reveal(current, centre: false)
        if select && !film { library.toggle(current, range: true) }
        refresh()
    }
    func handle(_ e: NSEvent) -> Bool {
        let m = e.modifierFlags.intersection([.command, .control, .option])
        guard m.isEmpty else { return false }
        let page = pane.contentView.bounds.height * 0.9, y = pane.contentView.bounds.minY
        switch e.specialKey {
        case .leftArrow: move(-1, 0, select: e.modifierFlags.contains(.shift))
        case .rightArrow: move(1, 0, select: e.modifierFlags.contains(.shift))
        case .upArrow: move(0, -1, select: e.modifierFlags.contains(.shift))
        case .downArrow: move(0, 1, select: e.modifierFlags.contains(.shift))
        case .home: current = 0; reveal(0, centre: false); refresh()
        case .end: current = max(0, library.count - 1); reveal(current, centre: false); refresh()
        case .pageUp: scroll(to: y - page)
        case .pageDown: scroll(to: y + page)
        case .delete, .deleteForward: switch pointed { case .nothing: break; case .selection: host?.trash(nil); case .one(let i): host?.trash(i) }
        case .carriageReturn, .enter: if library.count > 0 { host?.openPicture(current) }
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case " ": if library.count > 0 { library.toggle(current, range: false) }
            case "s": if library.count > 0 { library.star(library.selection.isEmpty ? current : nil) }
            case "\u{1b}": host?.escape()
            default: return false
            }
        }
        return true
    }
}

extension TileCanvas: NSMenuItemValidation {
    func validateMenuItem(_ i: NSMenuItem) -> Bool { i.action == #selector(undo(_:)) ? lib2.canUndo : i.action == #selector(copy(_:)) ? gallery.pointed != .nothing : true }
    override func keyDown(with e: NSEvent) { if !gallery.handle(e) { super.keyDown(with: e) } }
    override func selectAll(_ sender: Any?) { lib2.selectAll() }
    @objc func copy(_ sender: Any?) { gallery.host?.copyPictures() }
    @objc func undo(_ sender: Any?) { gallery.host?.undoTrash() }
    private var lib2: Library { gallery.library }
}

final class Holder: NSView {
#if TESTING
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
#endif
}

final class GalleryScroll: NSScrollView {
    weak var gallery: GalleryView?
    var sideways = false
    override func scrollWheel(with e: NSEvent) {
        if !e.modifierFlags.isDisjoint(with: [.command, .control]), let g = gallery {
            g.resizeTiles(exp(max(-40, min(40, e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 8))) * 0.006), at: g.convert(e.locationInWindow, from: nil))
        } else if sideways, abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) {
            // A wheel turns up and down, the strip goes sideways.
            let c = contentView, x = c.bounds.minX - e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 24)
            c.scroll(to: CGPoint(x: max(0, min(x, (documentView?.frame.width ?? 0) - c.bounds.width)), y: 0))
            reflectScrolledClipView(c)
        } else { super.scrollWheel(with: e) }
    }
}
