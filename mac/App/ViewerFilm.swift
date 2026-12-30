import AppKit

/// The frosted glass of the window. It stays glass when another window is in front, because pictures are often looked at
/// next to another app. With Reduce Transparency on, macOS itself draws these materials solid.
class Frost: NSVisualEffectView {
    /// Behind pictures the lightest frost, behind text a denser one.
    static let open = NSVisualEffectView.Material.hudWindow, text = NSVisualEffectView.Material.menu
    private let veil = Veil()
    /// 0 is a solid window, 1 the bare glass.
    var clear = 0.0 { didSet { veil.alpha = material == Frost.text ? pow(1 - clear, 1.5) : 1 - clear } }
    var veiled: Double { veil.alpha }
    var black: Bool { get { veil.black } set { veil.black = newValue } }
    init(_ m: NSVisualEffectView.Material) {
        super.init(frame: .zero)
        material = m
        blendingMode = .behindWindow
        state = .active
        veil.wantsLayer = true
        veil.autoresizingMask = [.width, .height]
        addSubview(veil)
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Lies on the glass and says how much of it is seen. It also keeps the text readable when a white window is behind a
/// dark one, or a dark window behind a light one.
final class Veil: NSView {
    var alpha = 1.0 { didSet { if alpha != oldValue { needsDisplay = true } } }
    var black = false { didSet { if black != oldValue { needsDisplay = true } } }
    /// The same at every transparency. It once grew darker as it thinned, and the window was darkest in the middle of the slider.
    static func tone(_ night: Bool) -> Double { night ? 0.12 : 0.93 }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let night = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = black ? .black : CGColor(gray: Self.tone(night), alpha: alpha)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A part of the window that keeps the mouse for itself.
class Plate: Frost {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) {}
    override func mouseDragged(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {}
    override func scrollWheel(with e: NSEvent) {}
    override func magnify(with e: NSEvent) {}
    override func rightMouseDown(with e: NSEvent) {}
}

/// The row of small pictures under the open one.
@MainActor
final class ViewerFilm: Plate {
    static let tall = 96.0
    private let library: Library, thumbs: Thumbs
    private let scroll = GalleryScroll(), canvas = FilmCanvas()
    private(set) var places = TileLayout()
    private(set) var current = 0
    private var tiles: [Int: Tile] = [:], spare: [Tile] = []
    var pick: (Int) -> Void = { _ in }
    var on = false { didSet { if on != oldValue { rebuild() } } }

    init(library: Library, thumbs: Thumbs) {
        self.library = library
        self.thumbs = thumbs
        super.init(Frost.open)
        canvas.film = self
        scroll.documentView = canvas
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.hasHorizontalScroller = true
        scroll.sideways = true
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ s: NSSize) {
        let wider = s.width != frame.width
        super.setFrameSize(s)
        scroll.frame = CGRect(x: 12, y: 0, width: max(1, s.width - 24), height: s.height)
        if wider { fit(); centre(animated: false) }
    }
    private func fit() { canvas.setFrameSize(CGSize(width: max(scroll.contentSize.width, places.length), height: Self.tall)) }
    /// The places come from all pictures shown, whatever way the library shows them.
    func rebuild() {
        places = on ? library.filmLayout() : TileLayout()
        for t in tiles.values { t.clear(); spare.append(t) }
        tiles = [:]
        fit()
        centre(animated: false)
        refresh()
    }
    func show(_ i: Int, animated: Bool) {
        current = i
        guard on else { return }
        centre(animated: animated)
        refresh()
    }
    private func centre(animated: Bool) {
        guard places.rects.indices.contains(current) else { return }
        let clip = scroll.contentView, p = CGPoint(x: max(0, min(places.rects[current].midX - clip.bounds.width / 2, canvas.frame.width - clip.bounds.width)), y: 0)
        if animated && !Motion.none {
            NSAnimationContext.runAnimationGroup { $0.duration = Motion.time(0.18); clip.animator().setBoundsOrigin(p) }
        } else { clip.scroll(to: p) }
        scroll.reflectScrolledClipView(clip)
    }
    @objc func refresh() {
        guard on, let window else { return }
        let seen = scroll.contentView.bounds
        let need = places.visible(seen.minX - 300, seen.maxX + 300).clamped(to: 0..<min(places.rects.count, library.count))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (i, t) in tiles where !need.contains(i) { t.clear(); spare.append(t); tiles[i] = nil }
            for i in need {
                guard let p = library.picture(i) else { continue }
                let t = tiles[i] ?? spare.popLast() ?? Tile()
                if t.layer.superlayer == nil { canvas.layer!.addSublayer(t.layer) }
                tiles[i] = t
                t.show(i, p, frame: places.rects[i].offsetBy(dx: 0, dy: 12), look: .init(kind: .strip, radius: 4, marked: false, hot: false, cursor: false, current: i == current, ghost: false, scale: window.backingScaleFactor), thumbs: thumbs)
            }
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
    func index(at p: CGPoint) -> Int? { places.index(at: CGPoint(x: p.x, y: p.y - 12)) }
    /// The middle of a small picture, in this view.
    func middle(_ i: Int) -> CGPoint { let r = places.rects[i]; return convert(CGPoint(x: r.midX, y: r.midY + 12), from: canvas) }
    fileprivate func names() -> [Any] {
        tiles.keys.sorted().compactMap { i in
            guard let p = library.picture(i), let t = tiles[i], let window else { return nil }
            let e = TileElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(p.name)
            e.setAccessibilitySelected(i == current)
            e.setAccessibilityParent(canvas)
            e.setAccessibilityFrame(window.convertToScreen(canvas.convert(t.frame, to: nil)))
            e.press = { [weak self] in self?.pick(i) }
            return e
        }
    }
}

private final class FilmCanvas: NSView {
    weak var film: ViewerFilm?
    private var pressed: Int?
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer = StillLayer() }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
#if TESTING
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
#endif
    override func mouseDown(with e: NSEvent) { pressed = film?.index(at: convert(e.locationInWindow, from: nil)) }
    override func mouseUp(with e: NSEvent) {
        if let i = pressed, film?.index(at: convert(e.locationInWindow, from: nil)) == i { film?.pick(i) }
        pressed = nil
    }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityChildren() -> [Any]? { film?.names() }
}
