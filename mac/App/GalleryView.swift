import AppKit
import Combine
import SwiftUI

@MainActor
protocol GalleryHost: AnyObject {
    func openPicture(_ index: Int)
    func menu(for card: Card) -> NSMenu
    func added(_ count: Int, to album: Int)
    func menu(for index: Int) -> NSMenu
    func escape()
    func trash(_ index: Int?)
    func copyPictures()
    func undoTrash()
    func say(_ text: String)
}
/// What a key or a menu of the window works on. Never a picture that nobody pointed at.
enum Pointed: Equatable { case nothing, selection, one(Int) }

/// Gives the files to another app, always as copies. Inside this one the pictures go into an album or to another place in it.
@MainActor
final class PictureDrag: NSObject, NSDraggingSource {
    static let shared = PictureDrag()
    private(set) var ids: Set<Int> = []      // on the way now; only what is in the library
#if TESTING
    var asked: (([URL]) -> Void)?
#endif
    func start(_ pictures: [Picture], from view: NSView, _ e: NSEvent, thumbs: Thumbs) {
        guard !pictures.isEmpty else { return }
        ids = Set(pictures.map(\.id).filter { $0 > 0 })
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
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .outsideApplication ? .copy : [.copy, .move, .generic] }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { ids = [] }
    func ignoreModifierKeys(for s: NSDraggingSession) -> Bool { true }
}

/// The title of the group that is seen. It stays at the top until the next one pushes it away. The mouse goes through it, so that the
/// wheel and drags work as elsewhere; the canvas leaves out what lies under it.
@MainActor
final class StickyTitle: NSVisualEffectView {
    static let height = 32.0, inset = 8.0
    let title = Tile.text(15, .semibold, .end), count = Tile.text(12, .regular, .end)
    private let text = FlippedView()
    init() {
        super.init(frame: .zero)
        material = .headerView
        blendingMode = .withinWindow
        state = .active
        isHidden = true
        text.wantsLayer = true
        text.layer = StillLayer()
        text.layer!.addSublayer(title)
        text.layer!.addSublayer(count)
        text.autoresizingMask = [.width, .height]
        addSubview(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The tiles inside a scroll view: all pictures, or the row of small ones under the film strip.
@MainActor
final class TileCanvas: NSView {
    unowned let gallery: GalleryView
    let strip: Bool
    private var tiles: [Int: Tile] = [:], spare: [Tile] = [], titles: [(CATextLayer, CATextLayer)] = []
    private var cards: [String: CardTile] = [:], hotCard: String?, pressedCard: String?, target: String?
    private let mark = StillLayer()
    let line = Floating(EmptyView())        // tells of duplicates above the pictures
    private var lineLook: CopyLine.Look?, lineWidth = 0.0
    let hover = HoverFilm()
    private var hot: Int?, pressed: Int?, pressedAt = CGPoint.zero
    private var lib: Library { gallery.library }

    init(_ g: GalleryView, strip: Bool) {
        gallery = g
        self.strip = strip
        super.init(frame: .zero)
        wantsLayer = true
        layer = StillLayer()
        if !strip { registerForDraggedTypes([.fileURL]) }
        mark.isHidden = true
        mark.cornerRadius = 1.5
        mark.zPosition = 1
        layer!.addSublayer(mark)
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

    var active: Bool { lib.film == strip }
#if TESTING
    func markColour(_ i: Int) -> CGColor? { tiles[i]?.markColour }
    func told(_ i: Int) -> (path: String, room: Double, need: Double)? { tiles[i]?.told }
    func pillOnPicture(_ i: Int) -> Bool { tiles[i]?.pillOnPicture ?? false }
    var drawn: Int { tiles.values.filter { $0.drawn }.count }
    var cardsDrawn: Int { cards.values.filter { $0.drawn }.count }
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
                                                   cursor: !strip && gallery.keys && gallery.current == i, current: gallery.current == i, ghost: !strip && gallery.opened == i, scale: scale, moment: lib.moment(p), copy: strip ? .none : lib.copyState(p), old: !strip && lib.isKnownOnCard(p)), thumbs: gallery.thumbs)
            }
            hover.follow(gallery.opened == nil ? hot.flatMap { lib.picture($0) } : nil, hot.flatMap { tiles[$0] })
            placeLine()
            showTitles(from, to, scale)
            showCards(from, to, scale)
        }
    }
    private func placeLine() {
        guard !strip, lib.folderCopies > 0 else { if line.superview != nil { line.removeFromSuperview() }; return }
        let title = lib.input.grouped ? lib.layout.headings.first : nil, x = max(12, lib.margin)
        let look = CopyLine.Look(count: lib.folderCopies, deep: lib.folderCopiesDeep, beside: title != nil, short: title != nil && bounds.width < (lib.folderCopiesDeep ? 1000 : 800))
        if look != lineLook { lineLook = look; line.rootView = AnyView(CopyLine(library: lib, look: look)); lineWidth = line.fittingSize.width }
        if line.superview == nil { addSubview(line) }
        let f = title.map { CGRect(x: bounds.width - x - lineWidth, y: $0.pos - 2, width: lineWidth, height: 24) } ?? CGRect(x: x, y: lib.copyLine, width: bounds.width - 2 * x, height: 38)
        if line.frame != f { line.frame = f }
    }
    private func showCards(_ from: Double, _ to: Double, _ scale: Double) {
        var used: Set<String> = []
        if !strip {
            for (n, (c, r)) in zip(lib.cards, lib.cardLayout.rects).enumerated() where r.maxY >= from - 300 && r.minY <= to + 300 {
                let t = cards[c.key] ?? CardTile()
                if cards[c.key] == nil { cards[c.key] = t; layer!.addSublayer(t.layer) }
                t.show(c, frame: r, hot: hotCard == c.key, target: target == c.key, cursor: gallery.keys && gallery.card == n, scale: scale, thumbs: gallery.thumbs)
                used.insert(c.key)
            }
        }
        for (k, t) in cards where !used.contains(k) { t.clear(); cards[k] = nil }
        if let h = hotCard, !used.contains(h) { hotCard = nil }
    }
    private func clear() { hover.stop(); if !strip, line.superview != nil { line.removeFromSuperview() }; for t in cards.values { t.clear() }; cards = [:]; hotCard = nil; for t in tiles.values { t.clear(); spare.append(t) }; tiles = [:]; hot = nil; titles.forEach { $0.0.isHidden = true; $0.1.isHidden = true } }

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
                let (a, b) = titles[used], text = strip ? lib.headingTitle(h[i]) : lib.headingName(h[i])
                a.isHidden = !strip && i == gallery.stuck; b.isHidden = strip || a.isHidden
                a.string = text; a.contentsScale = scale; b.contentsScale = scale
                a.foregroundColor = (strip ? NSColor.secondaryLabelColor : NSColor.labelColor).cgColor
                b.foregroundColor = NSColor.secondaryLabelColor.cgColor
                if strip {
                    // It stays in sight until the next one comes.
                    let room = max(30, (i + 1 < h.count ? h[i + 1].pos : lib.layout.length) - h[i].pos - 10)
                    let w = min(room, ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width) + 2)
                    a.frame = CGRect(x: max(h[i].pos, min(from + 4, h[i].pos + room - w)), y: 2, width: w, height: 16)
                } else { place(a, b, text, h[i], y: h[i].pos, before: i == 0 && line.superview != nil ? line.frame.minX - 16 : .infinity) }
                used += 1
                i += 1
            }
        }
        for t in titles[used...] { t.0.isHidden = true; t.1.isHidden = true }
    }

    private func place(_ a: CATextLayer, _ b: CATextLayer, _ text: String, _ h: TileLayout.Heading, y: Double, before end: Double = .infinity) {
        let x = max(16, lib.margin), w = min(max(40, end - x - 100), ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold)]).width) + 2)
        a.frame = CGRect(x: x, y: y, width: w, height: 20)
        let room = max(0, min(end, bounds.width - x) - x - w - 10)
        b.string = Self.line(lib.amount(h.count), lib.headingPlace(h), room)
        b.frame = CGRect(x: x + w + 10, y: y + 3, width: max(room, 100), height: 17)
    }
    /// The number of pictures and where the folder is. What does not fit goes from the left: the nearest folder says the most.
    static func line(_ amount: String, _ place: [String], _ room: Double) -> String {
        var rest = place[...], cut = false
        while !rest.isEmpty {
            let s = amount + "  ·  " + (cut ? "… › " : "") + rest.joined(separator: " › ")
            if (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + 2 <= room || rest.count == 1 { return s }
            rest = rest.dropFirst(); cut = true
        }
        return amount
    }
    func fill(_ s: StickyTitle, _ h: TileLayout.Heading) {
        let text = lib.headingName(h), scale = window?.backingScaleFactor ?? 2
        effectiveAppearance.performAsCurrentDrawingAppearance {
            s.title.string = text; s.title.contentsScale = scale; s.count.contentsScale = scale
            s.title.foregroundColor = NSColor.labelColor.cgColor; s.count.foregroundColor = NSColor.secondaryLabelColor.cgColor
            place(s.title, s.count, text, h, y: StickyTitle.inset)
        }
    }

    // MARK: Mouse

    func index(at p: CGPoint) -> Int? { !strip && gallery.covered(p) ? nil : lib.layout.index(at: strip ? CGPoint(x: p.x, y: p.y - 4) : p) }
    func card(at p: CGPoint) -> Card? { strip ? nil : lib.cardLayout.index(at: p).flatMap { lib.cards.indices.contains($0) ? lib.cards[$0] : nil } }
    static var still = false        // the pictures for the web are taken without the light under the mouse
    private func setHot(_ i: Int?, _ c: Card? = nil) { if Self.still { return }; if hot != i || hotCard != c?.key { hot = i; hotCard = c?.key; refresh() } }
    func findHot() {
        guard let window, window.isKeyWindow, active else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let over = visibleRect.contains(p) && !gallery.busy
        setHot(over ? index(at: p) : nil, over ? card(at: p) : nil)
    }
#if TESTING
    /// The mouse of the person at the computer, while a test points at a tile. Events of the test have no time.
    static var alone = false, others = 0
    private func foreign(_ e: NSEvent) -> Bool { guard Self.alone, e.timestamp != 0 else { return false }; Self.others += 1; return true }
#else
    private func foreign(_ e: NSEvent) -> Bool { false }
#endif
    override func mouseMoved(with e: NSEvent) { if !gallery.busy, !foreign(e) { let p = convert(e.locationInWindow, from: nil); setHot(index(at: p), card(at: p)) } }
    override func mouseExited(with e: NSEvent) { if !foreign(e) { setHot(nil) } }
    override func mouseDown(with e: NSEvent) {
        gallery.takeKeys()
        pressedAt = convert(e.locationInWindow, from: nil)
        pressed = index(at: pressedAt)
        pressedCard = card(at: pressedAt)?.key
    }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let i = pressed, hypot(p.x - pressedAt.x, p.y - pressedAt.y) > 5 else { return }
        pressed = nil
        gallery.drag(i, from: self, e)
    }
    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let c = pressedCard { pressedCard = nil; if card(at: p)?.key == c { lib.scope = c }; return }
        guard let i = pressed, index(at: p) == i else { pressed = nil; return }
        pressed = nil
        if strip { gallery.show(i); return }
        if tiles[i]?.onPill(p) == true { gallery.tick(i); return }
        let m = e.modifierFlags
        let onCircle = tiles[i].map { $0.circleFrame(lib.mode == .list).insetBy(dx: -6, dy: -6).contains(CGPoint(x: p.x - $0.frame.minX, y: p.y - $0.frame.minY)) } ?? false
        if m.contains(.shift) || m.contains(.command) || onCircle { gallery.choose(i, range: m.contains(.shift)) } else { gallery.touch(i) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        let p = convert(e.locationInWindow, from: nil)
        if let c = card(at: p) { return gallery.host?.menu(for: c) }
        return index(at: p).flatMap { gallery.host?.menu(for: $0) }
    }

    // MARK: Pictures dropped on an album or on another place in it

    enum Drop: Equatable { case none, album(Int, String), place(Int, after: Bool) }
    func drop(_ ids: Set<Int>, at p: CGPoint) -> Drop {
        guard !ids.isEmpty, !strip else { return .none }
        if let c = card(at: p) { return c.kind == .album ? .album(c.album, c.key) : .none }
        guard lib.scopeAlbum != 0, lib.count > 0 else { return .none }
        // In a gap the nearest picture of the row counts.
        let r = lib.layout.rects, row = lib.layout.visible(p.y - 12, p.y + 12)
        guard let i = lib.layout.index(at: p) ?? row.min(by: { hypot(r[$0].midX - p.x, r[$0].midY - p.y) < hypot(r[$1].midX - p.x, r[$1].midY - p.y) }) else { return .none }
        return .place(i, after: lib.mode == .list ? p.y > r[i].midY : p.x > r[i].midX)
    }
    private func showDrop(_ d: Drop) {
        let t: String? = if case .album(_, let k) = d { k } else { nil }
        if t != target { target = t; refresh() }
        guard case .place(let i, let after) = d else { mark.isHidden = true; return }
        let r = lib.layout.rects[i], half = max(3, lib.input.gap) / 2
        effectiveAppearance.performAsCurrentDrawingAppearance { mark.backgroundColor = Highlight.color.cgColor }
        mark.frame = lib.mode == .list ? CGRect(x: r.minX, y: (after ? r.maxY + 1 : r.minY - 1) - 1.5, width: r.width, height: 3)
            : CGRect(x: min(bounds.width - 3, max(0, (after ? r.maxX + half : r.minX - half) - 1.5)), y: r.minY, width: 3, height: r.height)
        mark.isHidden = false
    }
    @discardableResult func take(_ ids: Set<Int>, at p: CGPoint) -> Bool {
        switch drop(ids, at: p) {
        case .none: return false
        case .album(let a, _): lib.addToAlbum(a, ids: ids); gallery.host?.added(ids.count, to: a)
        case .place(let i, let after): lib.move(ids, to: i, after: after)
        }
        return true
    }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { draggingUpdated(s) }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
        let seen = visibleRect, y = convert(s.draggingLocation, from: nil).y
        if y < seen.minY + 40 { gallery.nudge(-14) } else if y > seen.maxY - 40 { gallery.nudge(14) }
        let d = drop(PictureDrag.shared.ids, at: convert(s.draggingLocation, from: nil))
        showDrop(d)
        switch d { case .none: return []; case .album: return .copy; case .place: return .move }
    }
    override func draggingExited(_ s: NSDraggingInfo?) { showDrop(.none) }
    override func draggingEnded(_ s: NSDraggingInfo) { showDrop(.none) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { showDrop(.none); return take(PictureDrag.shared.ids, at: convert(s.draggingLocation, from: nil)) }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityChildren() -> [Any]? {
        let shown: [Any] = strip ? [] : zip(lib.cards, lib.cardLayout.rects).compactMap { c, r in
            guard cards[c.key] != nil, let window else { return nil }
            let e = TileElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(c.starred ? "\(c.name), \(c.detail), " + tr("starred") : "\(c.name), \(c.detail)")
            e.setAccessibilityParent(self)
            e.setAccessibilityFrame(window.convertToScreen(convert(r, to: nil)))
            e.press = { [weak self] in self?.lib.scope = c.key }
            return e
        }
        return (!strip && line.superview != nil ? [line] : []) + shown + tiles.keys.sorted().compactMap { i in
            guard let p = lib.picture(i), let t = tiles[i], let window else { return nil }
            let e = TileElement()
            e.setAccessibilityRole(.button)
            let copy = lib.copyState(p) == .stays ? ", " + tr("Stays") : lib.isKnownOnCard(p) ? ", " + tr("Already imported") : ""
            e.setAccessibilityLabel((p.starred ? p.name + ", " + tr("starred") : p.name) + copy)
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
    let pane = GalleryScroll(), strip = GalleryScroll(), sticky = StickyTitle()
    private(set) var stuck = -1         // the group whose title stays at the top
    private let big = StillLayer()
    private let bigHolder = Holder()
    private var bigTicket: Thumbs.Ticket?, bigKey = ""
    private(set) var current = 0 { didSet { remember() } }        // of the film strip and of the arrow keys
    private(set) var card: Int?         // the arrow keys are on an album above the pictures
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
        pane.addSubview(sticky, positioned: .above, relativeTo: pane.contentView)      // under the scroller
        pane.verticalLineScroll = 48        // for a mouse wheel; a trackpad gives its own distance
        strip.hasHorizontalScroller = true
        strip.sideways = true
        bigHolder.wantsLayer = true
        big.masksToBounds = true
        big.contentsGravity = .resizeAspectFill
        bigHolder.layer!.addSublayer(big)
        [pane, bigHolder, strip].forEach(addSubview)
        bigHolder.onWheel = { [weak self] e in self?.wheelOverBig(e) }
        library.layoutChanged.sink { [weak self] in self?.laidOut() }.store(in: &bag)
        library.scopeChanged.sink { [weak self] in self?.toStart() }.store(in: &bag)
        library.$selection.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        NotificationCenter.default.addObserver(self, selector: #selector(colours), name: NSColor.systemColorsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private var film: Bool { library.film }

    @objc private func scrolled() { canvas.findHot(); refresh() }
    @objc private func colours() { refresh() }
    func refresh() { stick(); canvas.refresh(); stripCanvas.refresh(); showBig() }

    private func stick() {
        let h = library.input.grouped && !film ? library.layout.headings : [], y = pane.contentView.bounds.minY + StickyTitle.inset
        stuck = h.isEmpty || y < h[0].pos ? -1 : library.layout.headingAt(y)
        sticky.isHidden = stuck < 0
        guard stuck >= 0 else { return }
        let next = stuck + 1 < h.count ? h[stuck + 1].pos : .infinity
        sticky.frame = CGRect(x: 0, y: min(0, next - y - StickyTitle.height), width: pane.bounds.width, height: StickyTitle.height)
        canvas.fill(sticky, h[stuck])
    }
    /// A point of the canvas that lies under the title.
    func covered(_ p: CGPoint) -> Bool { !sticky.isHidden && p.y < pane.contentView.bounds.minY + sticky.frame.maxY && p.y >= pane.contentView.bounds.minY }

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
        if animated && !Motion.none {
            NSAnimationContext.runAnimationGroup { $0.duration = Motion.time(0.18); strip.contentView.animator().setBoundsOrigin(p) }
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
            canvas.setFrameSize(CGSize(width: bounds.width, height: max(pane.contentSize.height, library.length)))
        }
    }
    private func laidOut() {
        // New pictures that come before it must not push another one under the keys.
        if currentId != 0, keys || film || current > 0, let i = library.index(of: currentId) { current = i }
        else if current >= library.count { current = max(0, library.count - 1) }
        remember()
        if holding { return }
        if let c = card, c >= library.cards.count { card = nil }
        let changed = strip.isHidden == film
        fit()
        if changed { reveal(current, centre: true) }
        refresh()
        canvas.findHot()
    }
    private var currentId = 0     // the picture that `current` stands on
    private func remember() { currentId = library.picture(current)?.id ?? 0 }
    private func toStart() { currentId = 0; current = 0; card = nil; scroll(to: 0); scrollStrip(to: 0, animated: false); refresh() }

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
    func choose(_ i: Int, range: Bool) { current = i; card = nil; library.toggle(i, range: range) }
    func tick(_ i: Int) { current = i; card = nil; if !library.tickCopy(i) { host?.say(tr("One of the copies has to stay")) } }
    func show(_ i: Int) { current = i; reveal(i, centre: true); refresh() }
    func touch(_ i: Int) {
        current = i
        card = nil
        if !library.selection.isEmpty && !film { library.toggle(i, range: false) } else { host?.openPicture(i) }
    }
    func setCurrent(_ i: Int) { current = i }
    var pointed: Pointed { !library.selection.isEmpty ? .selection : library.count > 0 && card == nil && (keys || film) ? .one(current) : .nothing }
    /// A selected picture takes the whole selection with it.
    func drag(_ i: Int, from view: NSView, _ e: NSEvent) { PictureDrag.shared.start(library.pictures(library.isSelected(i) ? nil : i), from: view, e, thumbs: thumbs) }

    func reveal(_ i: Int, centre: Bool) {
        guard library.layout.rects.indices.contains(i) else { return }
        let r = library.layout.rects[i]
        if film { scrollStrip(to: r.midX - strip.contentView.bounds.width / 2, animated: !busy); return }
        let c = pane.contentView.bounds, m = library.margin, top = m + (library.input.grouped ? StickyTitle.height : 0)
        if centre { if r.minY < c.minY || r.maxY > c.maxY { scroll(to: r.midY - c.height / 2) } }
        else if r.minY - top < c.minY { scroll(to: r.minY - top) }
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
        guard !film, library.count > 0 || !library.cards.isEmpty else { return }
        // The picture under the pointer stays under it.
        keepingPlace(at: canvas.convert(p, from: self)) {
            if library.mode == .list && library.count > 0 { library.setRowSize(library.input.row * factor) } else { library.setTileSize(library.input.size * factor) }
        }
    }
    func nudge(_ by: Double) { scroll(to: pane.contentView.bounds.minY + by) }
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

    /// Over the large picture of the film strip the wheel goes to the next one, as in the viewer.
    private var turned = 0.0
    private func wheelOverBig(_ e: NSEvent) {
        guard film, library.count > 0, e.modifierFlags.isDisjoint(with: [.command, .control]), e.momentumPhase == [] else { return }
        let across = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), d = across ? e.scrollingDeltaX : e.scrollingDeltaY
        if e.phase == .began || d * turned < 0 { turned = 0 }
        guard d != 0 else { return }
        turned += e.hasPreciseScrollingDeltas ? d / 60 : (d < 0 ? -1 : 1)
        let steps = Int(turned)
        guard steps != 0 else { return }
        turned -= Double(steps)
        current = max(0, min(library.count - 1, current - steps))
        reveal(current, centre: true)
        refresh()
    }
    func move(_ dx: Int, _ dy: Int, select: Bool) {
        if !film, !library.cards.isEmpty, moveCards(dx, dy) { return }
        guard library.count > 0 else { return }
        if keys || film { current = library.layout.neighbour(current, dx, dy) }
        keys = true
        reveal(current, centre: false)
        if select && !film { library.toggle(current, range: true) }
        refresh()
    }
    /// The albums above the pictures: a grid, below its last row the pictures begin.
    private func moveCards(_ dx: Int, _ dy: Int) -> Bool {
        let n = library.cards.count, cols = library.cardLayout.columns, pictures = library.count > 0, r = library.cardLayout.rects
        guard r.count == n else { return false }
        if let c = card {
            var to = c + dx + dy * cols
            if to >= n && dy > 0 {
                if c / cols < (n - 1) / cols { to = n - 1 }
                else if pictures {
                    card = nil
                    let row = library.layout.rects.prefix { $0.minY == library.layout.rects[0].minY }
                    current = row.indices.min { abs(row[$0].midX - r[c].midX) < abs(row[$1].midX - r[c].midX) } ?? 0
                    reveal(current, centre: false)
                    refresh()
                    return true
                } else { to = c }
            }
            card = to < 0 ? (dy < 0 ? c : 0) : min(n - 1, to)
        } else if !pictures || !keys && current == 0 {
            card = 0
        } else if keys, dy < 0 ? library.layout.neighbour(current, 0, -1) == current : dx < 0 && current == 0 {
            let first = (n - 1) / cols * cols, x = library.layout.rects[current].midX
            card = dx < 0 ? n - 1 : (first..<n).min { abs(r[$0].midX - x) < abs(r[$1].midX - x) }
        } else { return false }
        keys = true
        let f = r[card!], c = pane.contentView.bounds
        if f.minY - CardLayout.pad < c.minY { scroll(to: f.minY - CardLayout.pad) } else if f.maxY + CardLayout.pad > c.maxY { scroll(to: f.maxY + CardLayout.pad - c.height) }
        refresh()
        return true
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
        case .home: current = 0; card = library.cards.isEmpty || film ? nil : 0; scroll(to: 0); if film { reveal(0, centre: false) }; refresh()
        case .end where library.count > 0: card = nil; current = max(0, library.count - 1); reveal(current, centre: false); refresh()
        case .pageUp: scroll(to: y - page)
        case .pageDown: scroll(to: y + page)
        case .delete, .deleteForward:
            if e.isARepeat { break }     // a held key would take one picture after another
            switch pointed { case .nothing: break; case .selection: host?.trash(nil); case .one(let i): host?.trash(i) }
        case .carriageReturn, .enter: if let c = card, library.cards.indices.contains(c) { library.scope = library.cards[c].key } else if library.count > 0 { host?.openPicture(current) }
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case " ": if card == nil, library.count > 0 { library.toggle(current, range: false) }
            case "s": if let c = card, library.selection.isEmpty, library.cards.indices.contains(c) { library.starPlace(library.cards[c].key) } else if library.count > 0 { library.star(library.selection.isEmpty ? current : nil) }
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
    var onWheel: ((NSEvent) -> Void)?
    override func scrollWheel(with e: NSEvent) { if let onWheel { onWheel(e) } else { super.scrollWheel(with: e) } }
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
