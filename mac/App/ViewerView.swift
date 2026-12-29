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
    func menu(for index: Int) -> NSMenu
    func trash(_ index: Int?)
    func copyPictures()
    func undoTrash()
}

/// One picture over the whole window. It grows from its tile and goes back into it.
@MainActor
final class ViewerView: NSView, NSMenuItemValidation {
    let library: Library, thumbs: Thumbs
    let model = ViewerModel()
    weak var host: ViewerHost?
    private(set) var index: Int?
    private var pictureId = 0
    private let art = StillLayer()
    /// The pictures lie beside each other on a reel. Fingers on a trackpad pull it, as on a phone; keys and the wheel move it by one.
    private let reel = CALayer(), beside: [Int: StillLayer] = [-2: StillLayer(), -1: StillLayer(), 1: StillLayer(), 2: StillLayer()]
    private let under = StillLayer()    // the former picture, while the new one is not ready
    private var lastStep = 0.0, pass = 0
    private(set) var pull = 0.0         // where the reel is, in points
    private var held = false, heldFrom = 0.0, axis = 0, speed = 0.0, lastPull = 0.0
    private(set) var sliding = false
    private let message = Tile.text(15, .regular, .end)
    private(set) var zoom = 1.0
    private(set) var shift = CGPoint.zero
    private(set) var bare = false       // controls hidden by a click
    private(set) var moving = false
    private var leaving = false
    private var ticket: Thumbs.Ticket?, ahead: [Thumbs.Ticket] = [], shownKey = ""
    private(set) var sharp = false      // the large picture is shown
    private var pressed: CGPoint?, before = CGPoint.zero, dragged = false
    private var swipe = 0.0, swiped = false, lastScroll = 0.0
    /// The details come in from the right, the small pictures from below. The picture gets the room that is left.
    let side = Plate(Frost.text), film: ViewerFilm
    static let sideWidth = 290.0
    private(set) var bars: [NSView] = []
    private let strip = DragStrip()
    private var bag: Set<AnyCancellable> = []
    static let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)

    init(library: Library, thumbs: Thumbs) {
        self.library = library
        self.thumbs = thumbs
        film = ViewerFilm(library: library, thumbs: thumbs)
        super.init(frame: .zero)
        wantsLayer = true
        art.masksToBounds = true
        art.contentsGravity = .resizeAspectFill
        art.minificationFilter = .trilinear
        message.string = tr("This picture cannot be read")
        message.alignmentMode = .center
        for l in [under] + beside.values {
            l.masksToBounds = true
            l.contentsGravity = .resizeAspectFill
            l.minificationFilter = .trilinear
            l.isHidden = true
            reel.addSublayer(l)
        }
        reel.addSublayer(art)
        layer!.addSublayer(reel)
        layer!.addSublayer(message)
        isHidden = true
        addSubview(strip)
        bars = [Floating(ViewerBack(viewer: self)), Floating(ViewerBottom(model: model, library: library, viewer: self)), Floating(ViewerTitle(model: model))]
        let details = NSHostingView(rootView: ViewerDetails(model: model, close: { [weak self] in self?.toggleDetails() }))
        details.sizingOptions = []
        details.safeAreaRegions = []
        details.autoresizingMask = [.width, .height]
        side.addSubview(details)
        film.pick = { [weak self] i in if let self, let now = self.index { self.step(i - now); self.window?.makeFirstResponder(self) } }
        addSubview(film); addSubview(side)
        for b in bars { b.alphaValue = 0; addSubview(b) }
        library.$settings.map(\.pictureSize).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.free = false; self?.shift = .zero; self?.showControls() }.store(in: &bag)
        library.$settings.map(\.viewerFilm).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.showControls() }.store(in: &bag)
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
    private var duration: Double { Motion.time(0.28) }

    // MARK: Where the picture is

    private var aside: Bool { active && !leaving && !bare && model.details }
    private var filmed: Bool { active && !leaving && !bare && library.settings.viewerFilm }
    /// How much the small pictures take at the bottom.
    var lift: Double { filmed ? ViewerFilm.tall : 0 }
    var area: CGRect { CGRect(x: 0, y: 0, width: max(1, bounds.width - (aside ? Self.sideWidth : 0)), height: max(1, bounds.height - lift)) }
    private var fit: CGSize { fit(model.picture) }
    private func fit(_ p: Picture?) -> CGSize {
        let a = p?.aspect ?? 1, h = min(area.height, area.width / a)
        return CGSize(width: h * a, height: h)
    }
    /// The zoom counts from the size that fits the window. Home is where a picture starts and where 0 goes back to:
    /// fit = the whole picture, never enlarged; fill = as large as the window; actual = one point of it is one point of the screen.
    var home: Double { home(model.picture) }
    private func home(_ p: Picture?) -> Double {
        let size = library.settings.pictureSize, fit = fit(p)
        guard size != "fill", let p, p.width > 0, fit.width > 0 else { return 1 }
        let actual = Double(p.width) / (window?.backingScaleFactor ?? 2) / fit.width
        return size == "actual" ? actual : min(1, actual)
    }
    private var free = false            // zoomed by hand
    private func goHome() { free = false; place(home, .zero) }
    func setSize(_ s: String) {
        if s == library.settings.pictureSize { goHome() } else { free = false; library.setPictureSize(s) }
    }
    func toggleActual() { setSize(library.settings.pictureSize == "actual" ? "fit" : "actual") }
    var pictureFrame: CGRect { frame(fit, zoom, shift) }
    private func frame(_ fit: CGSize, _ zoom: Double, _ shift: CGPoint) -> CGRect {
        let w = fit.width * zoom, h = fit.height * zoom, scale = window?.backingScaleFactor ?? 2
        // On whole points of the screen, or a picture at its actual size would be blurred.
        func whole(_ v: Double) -> Double { (v * scale).rounded() / scale }
        return CGRect(x: whole((area.width - w) / 2 + shift.x), y: whole((area.height - h) / 2 + shift.y), width: w, height: h)
    }
    private func place(_ z: Double, _ s: CGPoint) {
        zoom = z
        let spareX = max(0, (fit.width * z - area.width) / 2), spareY = max(0, (fit.height * z - area.height) / 2)
        shift = CGPoint(x: min(spareX, max(-spareX, s.x)), y: min(spareY, max(-spareY, s.y)))
        art.frame = pictureFrame
        load()
        window?.invalidateCursorRects(for: self)
    }
    func zoom(by factor: Double, at p: CGPoint) {
        guard active, !moving else { return }
        free = true
        let z = min(max(8, home * 2), max(min(1, home), zoom * factor)), q = z / zoom, cx = p.x - area.midX, cy = p.y - area.midY
        place(z, CGPoint(x: cx - (cx - shift.x) * q, y: cy - (cy - shift.y) * q))
    }
    override func layout() {
        super.layout()
        arrange()
    }
    private func arrange() {
        if active && !moving { place(free ? zoom : home, shift) }
        let a = area
        message.frame = CGRect(x: 0, y: a.midY - 10, width: a.width, height: 20)
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 10)
        side.frame = CGRect(x: aside ? a.width : bounds.width, y: 0, width: Self.sideWidth, height: bounds.height)
        film.frame = CGRect(x: 0, y: filmed ? a.height : bounds.height, width: a.width, height: ViewerFilm.tall)
        let sizes = bars.map(\.fittingSize)
        let full = window?.styleMask.contains(.fullScreen) ?? false, left = full ? 16.0 : 92
        // In one line with the window buttons, whose middle is 26 from the top.
        bars[0].frame = CGRect(x: left, y: (26 - sizes[0].height / 2).rounded(), width: sizes[0].width, height: sizes[0].height)
        // In the middle of the picture, as long as it does not touch the button.
        let room = a.width - bars[0].frame.maxX - 32, wide = min(sizes[2].width, max(60, room))
        bars[2].frame = CGRect(x: max(bars[0].frame.maxX + 16, ((a.width - wide) / 2).rounded()), y: (26 - sizes[2].height / 2).rounded(), width: wide, height: sizes[2].height)
        bars[1].frame = CGRect(x: ((a.width - sizes[1].width) / 2).rounded(), y: a.height - 22 - sizes[1].height, width: sizes[1].width, height: sizes[1].height)
    }
    /// Goes to the new places in one movement. What is added fades to nothing, so another change on the way does not jump.
    private func glide() {
        let layers = [art, side.layer, film.layer, bars[1].layer, bars[2].layer].compactMap { $0 }.filter { $0 !== art || !moving }
        let old = layers.map { ($0.position, $0.bounds.size) }
        if filmed { film.on = true }
        arrange()
        for (l, (p, size)) in zip(layers, old) {
            func add(_ path: String, _ from: NSValue, _ to: NSValue) {
                let x = CABasicAnimation(keyPath: path)
                x.fromValue = from; x.toValue = to
                x.isAdditive = true
                x.duration = duration
                x.timingFunction = Self.timing
                l.add(x, forKey: nil)
            }
            let d = CGPoint(x: p.x - l.position.x, y: p.y - l.position.y)
            if d != .zero { add("position", NSValue(point: d), NSValue(point: .zero)) }
            if l === art, size != l.bounds.size { add("bounds.size", NSValue(size: CGSize(width: size.width - l.bounds.width, height: size.height - l.bounds.height)), NSValue(size: .zero)) }
        }
        if !filmed { DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in if let self, !self.filmed { self.film.on = false } } }
    }

    // MARK: Opening and closing

    private func start(_ i: Int) {
        guard let p = library.picture(i) else { return }
        index = i
        pictureId = p.id
        model.picture = p; model.index = i; model.count = library.count
        free = false; zoom = home; shift = .zero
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
        film.show(i, animated: true)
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
        glide()
        window?.makeFirstResponder(self)
        move(from, pictureFrame, library.radius, 0, open: true) { [weak self] in
            guard let self else { return }
            self.load()     // the large picture waits for the end, so decoding cannot disturb the movement
            self.showControls()
        }
    }
    /// At once, for a picture that comes from outside or back from the Trash.
    func show(_ i: Int) {
        guard let host, library.picture(i) != nil else { return }
        let fresh = !active
        turn += 1
        endSlide()
        moving = false; leaving = false; bare = false; isHidden = false
        if fresh { model.details = false; _ = host.tileFrame(i) }     // brings the tile into view
        art.removeAllAnimations()
        start(i)
        art.cornerRadius = 0
        art.frame = pictureFrame
        load()
        window?.makeFirstResponder(self)
        if fresh { host.viewerMoves(open: true, duration: 0.01, timing: Self.timing) }
        showControls()
    }
    func close() {
        guard let i = index, let host, !leaving else { return }
        leaving = true
        endSlide()
        model.details = false
        showControls()
        let from = art.presentation()?.frame ?? pictureFrame
        zoom = 1; shift = .zero
        host.viewerControls(shown: true)
        move(from, host.tileFrame(i), 0, library.radius, open: false) { [weak self] in self?.gone() }
    }
    private func gone() {
        index = nil
        endSlide()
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
        let now = ProcessInfo.processInfo.systemUptime, quick = !library.settings.slides || now - lastStep < 0.15
        lastStep = now
        go(next, moves: !quick)
    }
    private func go(_ next: Int, moves: Bool) {
        guard let i = index else { return }
        let n = next - i, side = n > 0 ? 1 : -1, at = moves ? offset : 0
        let former = (art.contents, art.backgroundColor, art.frame)
        endSlide()
        start(next)
        art.cornerRadius = 0
        art.frame = pictureFrame
        guard moves else {
            // Going through many quickly just changes them.
            if art.contents == nil, message.isHidden { show(under, former, 0); art.backgroundColor = nil }
            return
        }
        sliding = true
        fill(jump: abs(n) > 1 ? side : nil)
        show(beside[-side]!, former, Double(-side) * pitch)
        slide(from: abs(n) > 1 ? Double(side) * pitch : max(-1.9 * pitch, min(1.9 * pitch, at + Double(side) * pitch)))
    }

    // MARK: The reel

    private var pitch: Double { area.width + 24 }
    /// Where the reel is on the screen now.
    private var offset: Double { sliding && !held ? reel.presentation().map { Double($0.transform.m41) } ?? pull : pull }
    private func show(_ l: StillLayer, _ p: (Any?, CGColor?, CGRect), _ x: Double) {
        l.contents = p.0; l.backgroundColor = p.1; l.frame = p.2.offsetBy(dx: x, dy: 0); l.isHidden = false
    }
    /// The neighbours get their places. After a jump only the former picture lies beside the open one.
    private func fill(jump: Int? = nil) {
        guard let i = index else { return }
        let pixels = max(1024, Int((max(bounds.width, bounds.height) * (window?.backingScaleFactor ?? 2) / 512).rounded(.up)) * 512)
        for (n, l) in beside {
            guard jump == nil, let p = library.picture(i + n) else { l.isHidden = true; l.contents = nil; continue }
            let image = p.readable ? thumbs.cached(p, pixels, large: true) ?? thumbs.cached(p, 1280) ?? thumbs.cached(p, 640) ?? thumbs.cached(p, 320) : nil
            show(l, (image, image == nil && p.readable ? art.backgroundColor ?? plate : nil, frame(fit(p), home(p), .zero)), Double(n) * pitch)
        }
    }
    private var plate: CGColor { var c = CGColor.clear; effectiveAppearance.performAsCurrentDrawingAppearance { c = NSColor.labelColor.withAlphaComponent(0.09).cgColor }; return c }
    private func set(_ x: Double) { pull = x; reel.transform = CATransform3DMakeTranslation(x, 0, 0); message.transform = reel.transform }
    private func slide(from x: Double) {
        pass += 1
        let mine = pass, time = duration
        sliding = true
        CATransaction.begin(); CATransaction.setDisableActions(true)
        set(0)
        for l in [reel, message] {
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = x; a.toValue = 0
            a.duration = time
            a.timingFunction = Self.timing
            l.add(a, forKey: "slide")
        }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in if let self, self.pass == mine { self.endSlide() } }
    }
    private func endSlide() {
        pass += 1
        sliding = false; held = false
        CATransaction.begin(); CATransaction.setDisableActions(true)
        reel.removeAnimation(forKey: "slide"); message.removeAnimation(forKey: "slide")
        set(0)
        for l in [under] + beside.values { l.isHidden = true; l.contents = nil }
        CATransaction.commit()
    }
    private func hold() {
        guard !held else { return }
        let x = offset, moved = sliding
        pass += 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        reel.removeAnimation(forKey: "slide"); message.removeAnimation(forKey: "slide")
        if !moved { fill() }
        set(x)
        CATransaction.commit()
        held = true; sliding = true; heldFrom = x; axis = 0; speed = 0; lastPull = ProcessInfo.processInfo.systemUptime
    }
    private func drag(_ dx: Double, _ dy: Double) {
        guard let i = index else { return }
        if axis == 0, dx != 0 || dy != 0 { axis = abs(dx) >= abs(dy) ? 1 : 2 }
        var d = axis == 2 ? dy : dx
        let now = ProcessInfo.processInfo.systemUptime, t = max(0.004, now - lastPull)
        speed = t > 0.1 ? 0 : speed * 0.4 + d / t * 0.6
        lastPull = now
        if pull + d > 0 && i == 0 || pull + d < 0 && i == library.count - 1 { d *= 0.3 }    // nothing there: it only gives way a little
        CATransaction.begin(); CATransaction.setDisableActions(true)
        set(max(-1.9 * pitch, min(1.9 * pitch, pull + d)))
        CATransaction.commit()
    }
    private func letGo() {
        guard held, let i = index else { return }
        let v = ProcessInfo.processInfo.systemUptime - lastPull > 0.1 ? 0 : speed / pitch, x = pull
        let n = abs(v) > 0.35 ? (v > 0 ? -1 : 1) : abs(x) > pitch / 2 ? (x > 0 ? -1 : 1) : 0
        // Back towards the open picture is no step, unless the reel was still coming in from there.
        if n != 0, x * Double(n) <= 0 || heldFrom * Double(n) > 0, (0..<library.count).contains(i + n) {
            lastStep = ProcessInfo.processInfo.systemUptime
            go(i + n, moves: true)
        } else { held = false; slide(from: x) }
    }
    /// For the test: how many pictures are drawn.
    var drawn: Int { ([art] + beside.values).filter { !$0.isHidden && $0.contents != nil && abs($0.frame.midX - art.frame.midX) < pitch * 1.5 }.count }
    /// While pictures are being read the order changes: stay on the same picture.
    private func follow() {
        guard active else { return }
        guard let i = library.index(of: pictureId), let p = library.picture(i) else {
            if library.count > 0, !leaving, !moving, let old = index { start(min(old, library.count - 1)); film.rebuild(); art.frame = pictureFrame; return }   // it is gone, the next one takes its place
            turn += 1; host?.viewerMoves(open: false, duration: 0.01, timing: Self.timing); gone(); return }
        let moved = i != index
        index = i
        model.index = i; model.count = library.count
        if model.picture != p { model.picture = p }
        if moved { host?.viewerChanged(i) }
        film.show(i, animated: false)
        film.rebuild()
        needsLayout = true
    }

    // MARK: The picture

    private func load() {
        guard let p = model.picture, p.readable, active else { return }
        let scale = window?.backingScaleFactor ?? 2
        if art.contents == nil { art.contents = thumbs.cached(p, 1280) ?? thumbs.cached(p, 640) ?? thumbs.cached(p, 320) }
        let screen = Int((max(bounds.width, bounds.height) * scale / 512).rounded(.up)) * 512
        let pixels = zoom > 1.2 || zoom > 1 && library.settings.pictureSize == "actual" ? 8192 : max(1024, screen), key = "\(p.id)/\(p.modified)/\(pixels)"
        guard key != shownKey else { return }
        if let i = thumbs.cached(p, pixels, large: true) { put(i); shownKey = key; return }
        if moving { return }
        shownKey = key
        ticket?.cancel()
        ticket = thumbs.load(p, pixels, large: true) { [weak self] i in
            guard let self, self.shownKey == key else { return }
            if let i { self.put(i) } else if self.art.contents == nil { self.message.isHidden = false; self.art.backgroundColor = nil; self.under.isHidden = true }
            self.prepare(screen)
        }
    }
    private func put(_ i: CGImage) { art.contents = i; art.backgroundColor = nil; sharp = true; under.isHidden = true; under.contents = nil }
    /// The next and the previous picture are made ready.
    private func prepare(_ pixels: Int) {
        ahead.forEach { $0.cancel() }
        guard let i = index, !free else { ahead = []; return }
        ahead = [i - 1, i + 1].compactMap { library.picture($0) }.filter { $0.readable && thumbs.cached($0, max(1024, pixels), large: true) == nil }
            .map { thumbs.load($0, max(1024, pixels), large: true) { _ in } }
    }

    // MARK: Controls

    var controls: Bool { active && !leaving && !bare && !moving }
    private func showControls() {
        if active { glide() }
        let on = controls
        NSAnimationContext.runAnimationGroup { c in
            c.duration = Motion.time(0.2)
            for b in bars { b.animator().alphaValue = on ? 1 : 0 }
        }
        if active && !leaving { host?.viewerControls(shown: !bare) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let v = super.hitTest(point) else { return nil }
        for b in bars where v.isDescendant(of: b) && !controls { return self }
        return v
    }

    override func resetCursorRects() { if zoom > 1 { addCursorRect(bounds, cursor: .openHand) } }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        pressed = convert(e.locationInWindow, from: nil); before = shift; dragged = false
    }
    override func mouseDragged(with e: NSEvent) {
        guard let start = pressed, !moving else { return }
        let p = convert(e.locationInWindow, from: nil)
        if zoom <= 1 {      // out into another app
            guard !dragged, hypot(p.x - start.x, p.y - start.y) > 8, let now = model.picture else { return }
            dragged = true
            pressed = nil
            PictureDrag.shared.start([now], from: self, e, thumbs: thumbs)
            return
        }
        if hypot(p.x - start.x, p.y - start.y) > 4 { dragged = true; NSCursor.closedHand.set() }
        if dragged { place(zoom, CGPoint(x: before.x + p.x - start.x, y: before.y + p.y - start.y)) }
    }
    override func mouseUp(with e: NSEvent) {
        defer { pressed = nil }
        guard pressed != nil, !moving else { return }
        if dragged { NSCursor.openHand.set(); return }
        bare.toggle()
        showControls()
    }
    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), fine = e.hasPreciseScrollingDeltas, stepping = library.settings.wheel != "zoom"
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY, d = abs(dx) > abs(dy) ? dx : dy
        if !e.modifierFlags.isDisjoint(with: [.command, .control]) || !stepping && (abs(dy) >= abs(dx) || free && zoom > 1) {
            zoom(by: exp(fine ? max(-60, min(60, dy)) * 0.006 : max(-4, min(4, dy)) * 0.12), at: p)
            return
        }
        if fine && free && zoom > 1 { place(zoom, CGPoint(x: shift.x + dx, y: shift.y + dy)); return }
        guard d != 0 || e.phase != [] else { return }
        if !fine { step(d < 0 ? 1 : -1); return }      // one picture for each notch of the wheel
        // One picture for one movement of the fingers. A mouse that scrolls smoothly has no phases, there a pause ends it.
        if e.phase == .began || e.phase == [] && e.momentumPhase == [] && e.timestamp - lastScroll > 0.25 { swipe = 0; swiped = false }
        lastScroll = e.timestamp
        if library.settings.slides, e.phase != [] || e.momentumPhase != [] {      // the picture follows the fingers
            if e.momentumPhase != [] || moving || leaving { return }
            if e.phase == .ended || e.phase == .cancelled { letGo(); return }
            if e.phase == .began || e.phase == .changed { hold(); drag(dx, dy) }
            return
        }
        guard e.momentumPhase == [], !swiped else { return }
        swipe += d
        if abs(swipe) > 50 { swiped = true; step(swipe < 0 ? 1 : -1) }
    }
    override func menu(for e: NSEvent) -> NSMenu? { moving ? nil : index.flatMap { host?.menu(for: $0) } }
    override func magnify(with e: NSEvent) { zoom(by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }
    override func keyDown(with e: NSEvent) {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { super.keyDown(with: e); return }
        let middle = CGPoint(x: area.midX, y: area.midY)
        switch e.specialKey {
        case .leftArrow: step(-1)
        case .rightArrow: step(1)
        case .delete, .deleteForward: if !e.isARepeat { host?.trash(index) }     // a held key would take one picture after another
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "\u{1b}": if model.details { model.details = false } else { close() }
            case " ": step(1)
            case "s": library.star(index)
            case "i": toggleDetails()
            case "f": toggleFilm()
            case "+", "=": zoom(by: 1.5, at: middle)
            case "-": zoom(by: 1 / 1.5, at: middle)
            case "0": goHome()
            case "1": toggleActual()
            default: super.keyDown(with: e)
            }
        }
    }
    @objc func copy(_ sender: Any?) { host?.copyPictures() }
    @objc func undo(_ sender: Any?) { host?.undoTrash() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { i.action == #selector(undo(_:)) ? library.canUndo : true }
    func toggleFilm() { let on = bare || !library.settings.viewerFilm; if bare { bare = false; showControls() }; library.setViewerFilm(on) }
    func toggleDetails() { let on = bare || !model.details; if bare { bare = false; showControls() }; model.details = on }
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

/// Alone beside the window buttons, in line with them.
struct ViewerBack: View {
    let viewer: ViewerView
    var body: some View {
        Button { viewer.close() } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30).contentShape(Circle()) }
            .buttonStyle(.plain).help(tr("Back to the pictures")).accessibilityLabel(tr("Back to the pictures"))
            .glassEffect(.regular, in: Circle())
    }
}
/// The name in the middle of the top, one line. The whole path is in its tip and in the details.
struct ViewerTitle: View {
    @ObservedObject var model: ViewerModel
    var body: some View {
        let path = model.picture?.shownFolder ?? "", folder = (path as NSString).lastPathComponent
        HStack(spacing: 8) {
            Text(verbatim: model.picture?.name ?? "").font(.system(size: 13, weight: .semibold)).layoutPriority(1)
            if !folder.isEmpty { Text(verbatim: folder).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 14).frame(height: 30)
        .glassEffect(.regular, in: Capsule())
        .help(path).accessibilityElement(children: .combine)
    }
}

struct ViewerBottom: View {
    @ObservedObject var model: ViewerModel
    private var guest: Bool { (model.picture?.id ?? 0) < 0 }     // not in the library, so without stars and albums
    @ObservedObject var library: Library
    let viewer: ViewerView
    var body: some View {
        HStack(spacing: 4) {
            RoundButton(symbol: "chevron.left", help: tr("Previous")) { viewer.step(-1) }.disabled(model.index == 0)
            RoundButton(symbol: "chevron.right", help: tr("Next")) { viewer.step(1) }.disabled(model.index + 1 >= model.count)
            if !guest { RoundButton(symbol: model.picture?.starred == true ? "star.fill" : "star", help: model.picture?.starred == true ? tr("Remove Star") : tr("Star")) { library.star(viewer.index) } }
            RoundButton(symbol: "info", help: tr("Details"), on: model.details) { viewer.toggleDetails() }
            RoundButton(symbol: "film", help: tr("Film Strip"), on: library.settings.viewerFilm) { viewer.toggleFilm() }
            RoundButton(symbol: "trash", help: tr("Move to Trash")) { viewer.host?.trash(viewer.index) }
            if !guest { AlbumMenu(library: library, target: { viewer.index }).padding(.horizontal, 8) }
        }
        .padding(5)
        .glassEffect(.regular, in: Capsule())
    }
}

struct ViewerDetails: View {
    @ObservedObject var model: ViewerModel
    let close: () -> Void
    private var rows: [(String, String)] {
        guard let p = model.picture else { return [] }
        let size = Int64(p.bytes).formatted(.byteCount(style: .file))
        return [(tr("Name"), p.name), (tr("Folder"), p.shownFolder), (p.takenFromFile ? tr("File date") : tr("Taken"), Grouping.dateTimeText(p.taken)),
                (tr("Size"), p.readable ? "\(p.width) × \(p.height), \(size)" : size), (tr("Camera"), p.camera)].filter { !$0.1.isEmpty }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(tr("Details")).font(.system(size: 16, weight: .semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(tr("Close Details")).accessibilityLabel(tr("Close Details"))
            }
            ForEach(rows, id: \.0) { r in
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.0).font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(verbatim: r.1).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.leading, 20).padding(.trailing, 14).padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
    }
}
