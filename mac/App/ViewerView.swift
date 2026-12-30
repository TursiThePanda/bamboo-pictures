import AppKit
import Combine
import CoreLocation
import SwiftUI

@MainActor
final class ViewerModel: ObservableObject {
    @Published var picture: Picture?
    @Published var index = 0
    @Published var count = 0
    @Published var details = false
    @Published var editor: EditorModel?
    @Published var plays = false        // a video that can be played, so its controls are in the bar
    @Published var tight = false        // and they need the room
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
    func make(_ kind: Making.Kind, _ index: Int?)
    func say(_ text: String)
    func showMap(_ at: CLLocationCoordinate2D)
    func outsideMenu(_ index: Int, before: @escaping @MainActor () -> Void) -> NSMenu
}

/// One picture over the whole window. It grows from its tile and goes back into it.
@MainActor
final class ViewerView: NSView, NSMenuItemValidation {
    let library: Library, thumbs: Thumbs
    let model = ViewerModel(), video = FilmPlayer()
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
    /// The editor has its panel at the same place. The picture then lies on a neutral grey, which does not change how its colours are seen.
    let editSide = Plate(Frost.text), marks = EditorFrame()
    private let grey = CALayer()
    private var editPanel: NSView?, waiting: Int?      // edits that are being written: the time of those before
    var editor: EditorModel? { model.editor }
#if TESTING
    var showing: CGImage? { art.contents.map { $0 as! CGImage } }
    var shownFrame: CGRect { art.frame }
#endif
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
        grey.opacity = 0
        layer!.addSublayer(grey)
        layer!.addSublayer(reel)
        layer!.addSublayer(message)
        isHidden = true
        addSubview(strip)
        bars = [Floating(ViewerBack(viewer: self).highlighted()), Floating(ViewerBottom(model: model, library: library, viewer: self).highlighted()), Floating(ViewerTitle(model: model).highlighted())]
        let details = NSHostingView(rootView: ViewerDetails(model: model, library: library, close: { [weak self] in self?.toggleDetails() }, go: { [weak self] in self?.show($0) }, large: { [weak self] in self?.host?.showMap($0) }).highlighted())
        details.sizingOptions = []
        details.safeAreaRegions = []
        details.autoresizingMask = [.width, .height]
        side.addSubview(details)
        film.pick = { [weak self] i in if let self, let now = self.index { self.step(i - now); self.window?.makeFirstResponder(self) } }
        marks.isHidden = true
        addSubview(marks); addSubview(film); addSubview(side); addSubview(editSide)
        for b in bars { b.alphaValue = 0; addSubview(b) }
        library.$settings.map(\.pictureSize).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.free = false; self?.shift = .zero; self?.showControls() }.store(in: &bag)
        library.$settings.map(\.viewerFilm).removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.showControls() }.store(in: &bag)
        library.layoutChanged.sink { [weak self] in self?.follow() }.store(in: &bag)
        video.$playing.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.wake() }.store(in: &bag)
        video.$failed.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] bad in if bad { self?.cannotPlay() } }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification).sink { [weak self] n in if let self, n.object as? NSWindow === self.window { self.video.pause() } }.store(in: &bag)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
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

    private var aside: Bool { active && !leaving && !bare && model.details && editor == nil }
    private var editing: Bool { active && !leaving && editor != nil }
    private var filmed: Bool { active && !leaving && !bare && library.settings.viewerFilm && !editing }
    /// How much the small pictures take at the bottom.
    var lift: Double { filmed ? ViewerFilm.tall : 0 }
    /// In the editor nothing lies over the picture, its edges are needed there.
    var area: CGRect { editing ? CGRect(x: 24, y: 60, width: max(1, bounds.width - Self.sideWidth - 48), height: max(1, bounds.height - 60 - 84)) : CGRect(x: 0, y: 0, width: max(1, bounds.width - (aside ? Self.sideWidth : 0)), height: max(1, bounds.height - lift)) }
    /// The open picture with the size it is shown in now.
    private var shape: Picture? {
        guard let e = editor, var p = model.picture else { return earlier ?? model.picture }
        p.width = max(1, Int(e.shown.width)); p.height = max(1, Int(e.shown.height))
        return p
    }
    /// The picture as it was before it got another shape, by a turn for example. It keeps its place until the new one is
    /// ready and both change together, or the old one would be pressed into the new shape for a moment.
    private var earlier: Picture?
    private var fit: CGSize { fit(shape) }
    private func fit(_ p: Picture?) -> CGSize {
        let a = p?.aspect ?? 1, h = min(area.height, area.width / a)
        return CGSize(width: h * a, height: h)
    }
    /// The zoom counts from the size that fits the window. Home is where a picture starts and where 0 goes back to:
    /// fit = the whole picture, never enlarged; fill = as large as the window; actual = one point of it is one point of the screen.
    var home: Double { home(shape) }
    private func home(_ p: Picture?) -> Double {
        let size = editing ? "fit" : library.settings.pictureSize, fit = fit(p)
        guard size != "fill", let p, !(p.vector && size == "fit"), p.width > 0, fit.width > 0 else { return 1 }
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
        return CGRect(x: whole(area.minX + (area.width - w) / 2 + shift.x), y: whole(area.minY + (area.height - h) / 2 + shift.y), width: w, height: h)
    }
    private func place(_ z: Double, _ s: CGPoint) {
        zoom = z
        let spareX = max(0, (fit.width * z - area.width) / 2), spareY = max(0, (fit.height * z - area.height) / 2)
        shift = CGPoint(x: min(spareX, max(-spareX, s.x)), y: min(spareY, max(-spareY, s.y)))
        art.frame = pictureFrame
        video.layer.frame = art.bounds
        marks.picture = pictureFrame
        load()
        window?.invalidateCursorRects(for: self)
    }
    func zoom(by factor: Double, at p: CGPoint) {
        guard active, !moving, editor?.mode ?? .light == .light else { return }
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
        let a = area, wide0 = editing ? bounds.width - Self.sideWidth : a.width
        grey.frame = bounds
        marks.frame = bounds
        editSide.frame = CGRect(x: editing ? bounds.width - Self.sideWidth : bounds.width, y: 0, width: Self.sideWidth, height: bounds.height)
        message.frame = CGRect(x: 0, y: a.midY - 10, width: a.width, height: 20)
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 10)
        side.frame = CGRect(x: aside ? a.width : bounds.width, y: 0, width: Self.sideWidth, height: bounds.height)
        film.frame = CGRect(x: 0, y: filmed ? a.height : bounds.height, width: a.width, height: ViewerFilm.tall)
        let sizes = bars.map(\.fittingSize)
        let full = window?.styleMask.contains(.fullScreen) ?? false, left = full ? 16.0 : 92
        // In one line with the window buttons, whose middle is 26 from the top.
        bars[0].frame = CGRect(x: left, y: (26 - sizes[0].height / 2).rounded(), width: sizes[0].width, height: sizes[0].height)
        // In the middle of the picture, as long as it does not touch the button.
        let room = wide0 - bars[0].frame.maxX - 32, wide = min(sizes[2].width, max(60, room))
        bars[2].frame = CGRect(x: max(bars[0].frame.maxX + 16, ((wide0 - wide) / 2).rounded()), y: (26 - sizes[2].height / 2).rounded(), width: wide, height: sizes[2].height)
        // One row in every width: first the bar of the position gets shorter, then the words go.
        if model.plays && !model.tight { roomy = sizes[1].width - FilmControls.long + FilmControls.short }
        let tight = model.plays && wide0 - 20 < roomy
        if tight != model.tight { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { if let self, self.model.tight != tight { self.model.tight = tight; self.needsLayout = true } } } }
        let long = model.plays ? min(sizes[1].width, wide0 - 20) : sizes[1].width
        bars[1].frame = CGRect(x: ((wide0 - long) / 2).rounded(), y: (editing ? bounds.height : a.height) - 22 - sizes[1].height, width: long, height: sizes[1].height)
    }
    /// Goes to the new places in one movement. What is added fades to nothing, so another change on the way does not jump.
    private func glide() {
        let layers = [art, side.layer, editSide.layer, film.layer, bars[1].layer, bars[2].layer].compactMap { $0 }.filter { $0 !== art || !moving }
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
        keepEdits()
        index = i
        pictureId = p.id
        model.picture = p; model.index = i; model.count = library.count
        earlier = nil
        free = false; zoom = home; shift = .zero
        shownKey = ""; sharp = false
        effectiveAppearance.performAsCurrentDrawingAppearance {
            message.foregroundColor = NSColor.secondaryLabelColor.cgColor
            art.backgroundColor = p.readable ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : nil
        }
        message.string = p.video ? tr("This video cannot be played here") : tr("This picture cannot be read")
        quiet = false
        video.show(p)
        if video.picture != nil { video.layer.frame = art.bounds; art.addSublayer(video.layer) }
        if model.plays != (video.picture != nil) { model.plays = video.picture != nil }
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
        endEditing(moves: false)
        leaving = true
        endSlide()
        model.details = false
        showControls()
        video.close()
        let from = art.presentation()?.frame ?? pictureFrame
        zoom = 1; shift = .zero
        host.viewerControls(shown: true)
        move(from, host.tileFrame(i), 0, library.radius, open: false) { [weak self] in self?.gone() }
    }
    private func gone() {
        video.close(); model.plays = false
        keepEdits()
        model.editor = nil; showEditor()
        waiting = nil; earlier = nil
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
        let now = ProcessInfo.processInfo.systemUptime, quick = !library.settings.slides || now - lastStep < 0.15 || editor != nil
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
        if editor != nil { openEditor() }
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
        if let old = waiting, p.edited == old {} else if model.picture != p {
            waiting = nil
            if !p.readable || p.video { earlier = nil }
            else if earlier == nil, editor == nil, art.contents != nil, let q = model.picture, q.width != p.width || q.height != p.height { earlier = q }
            model.picture = p
        }        // until they are written it stays as it was left
        if moved { host?.viewerChanged(i) }
        film.show(i, animated: false)
        film.rebuild()
        needsLayout = true
    }

    // MARK: The picture

    private func load() {
        guard let p = model.picture, p.readable, active, editor == nil, waiting == nil else { return }
        let scale = window?.backingScaleFactor ?? 2
        if art.contents == nil { art.contents = thumbs.cached(p, 1280) ?? thumbs.cached(p, 640) ?? thumbs.cached(p, 320) }
        let screen = Int((max(bounds.width, bounds.height) * scale / 512).rounded(.up)) * 512
        // A drawing is drawn again for the size it is shown in, in few steps.
        let long = max(fit.width, fit.height) * zoom * scale
        let pixels = p.vector ? [1024, 2048, 4096].first { Double($0) >= long } ?? 8192 : zoom > 1.2 || zoom > 1 && library.settings.pictureSize == "actual" ? 8192 : max(1024, screen), key = "\(p.id)/\(p.modified)/\(p.edited)/\(pixels)"
        guard key != shownKey else { return }
        if let i = thumbs.cached(p, pixels, large: true) { shownKey = key; put(i); return }
        if moving { return }
        shownKey = key
        ticket?.cancel()
        ticket = thumbs.load(p, pixels, large: true) { [weak self] i in
            guard let self, self.shownKey == key else { return }
            if let i { self.put(i) } else { self.settle() }
            if i == nil, self.art.contents == nil { self.message.isHidden = false; self.art.backgroundColor = nil; self.under.isHidden = true }
            self.prepare(screen)
        }
    }
    private func put(_ i: CGImage) { art.contents = i; art.backgroundColor = nil; sharp = true; under.isHidden = true; under.contents = nil; settle() }
    /// The picture that is shown now gets its own shape.
    private func settle() { if earlier != nil { earlier = nil; arrange() } }
    /// The next and the previous picture are made ready.
    private func prepare(_ pixels: Int) {
        ahead.forEach { $0.cancel() }
        guard let i = index, !free else { ahead = []; return }
        ahead = [i - 1, i + 1].compactMap { library.picture($0) }.filter { $0.readable && thumbs.cached($0, max(1024, pixels), large: true) == nil }
            .map { thumbs.load($0, max(1024, pixels), large: true) { _ in } }
    }

    // MARK: Controls

    var controls: Bool { active && !leaving && !bare && !moving && !quiet }
    /// While a video plays and the pointer rests, nothing lies over it.
    private(set) var quiet = false
    private var roomy = 0.0      // the least width of the bar with all its words
    private var rest: DispatchWorkItem?
    static var patience = 2.5
#if TESTING
    static var pointerAway = false      // the person at the computer may have the mouse over the window of the test
    private var pointer: CGPoint? { Self.pointerAway ? nil : window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } }
#else
    private var pointer: CGPoint? { window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } }
#endif
    private func wake() {
        rest?.cancel(); rest = nil
        if quiet { quiet = false; fade() }
        guard active, video.playing else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated {
            guard let self, self.video.playing, self.controls, !self.model.details else { return }
            if let p = self.pointer, self.bars.contains(where: { !$0.isHidden && $0.frame.contains(p) }) { self.wake(); return }
            self.quiet = true
            self.fade()
        } }
        rest = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: w)
    }
    func recolour() { film.refresh(); marks.needsDisplay = true }
    private func fade() {
        let on = controls
        NSAnimationContext.runAnimationGroup { c in c.duration = Motion.time(0.2); for b in bars { b.animator().alphaValue = on ? 1 : 0 } }
    }
    override func mouseMoved(with e: NSEvent) { if video.playing || quiet { wake() } }
    func playFilm() {
        guard active, !leaving, video.picture != nil else { return }
        video.toggle()
    }
    private func cannotPlay() { message.isHidden = false; message.string = tr("This video cannot be played here"); model.plays = false }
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
        guard let start = pressed, !moving, editor == nil || zoom > home else { return }
        let p = convert(e.locationInWindow, from: nil)
        if zoom <= 1 && editor == nil {      // out into another app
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
        if editor != nil { return }     // nothing is hidden there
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
        guard d != 0 || e.phase != [], editor == nil else { return }      // too easy to leave the picture by it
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
    override func menu(for e: NSEvent) -> NSMenu? { moving || editor != nil ? nil : index.flatMap { host?.menu(for: $0) } }
    override func magnify(with e: NSEvent) { zoom(by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil)) }
    override func keyDown(with e: NSEvent) {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { super.keyDown(with: e); return }
        let middle = CGPoint(x: area.midX, y: area.midY)
        switch e.specialKey {
        case .leftArrow: step(-1)
        case .rightArrow: step(1)
        case .delete where editor != nil, .deleteForward where editor != nil: if let e = editor, e.mode == .cover, e.picked != nil { e.uncover(e.picked) }
        case .delete, .deleteForward: if !e.isARepeat { host?.trash(index) }     // a held key would take one picture after another
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "\u{1b}" where editor != nil, "\r" where editor != nil: if editor!.picking { editor!.picking = false } else if editor!.mode != .light { editor!.mode = .light } else { endEditing() }
            case "e": if editor == nil { edit() } else { endEditing() }
            case "r": rotate(clockwise: !e.modifierFlags.contains(.shift))
            case "b" where editor != nil: editor!.before.toggle()
            case "i" where editor != nil, "f" where editor != nil, " " where editor != nil, "1" where editor != nil: break
            case "\u{1b}": if model.details { model.details = false } else { close() }
            case " ": if video.picture != nil { if !e.isARepeat { playFilm() } } else { step(1) }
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
    @objc func undo(_ sender: Any?) { if let e = editor { e.undo() } else { host?.undoTrash() } }
    @objc func redo(_ sender: Any?) { editor?.redo() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(undo(_:)): editor?.canUndo ?? library.canUndo
        case #selector(redo(_:)): editor?.canRedo ?? false
        default: true
        }
    }

    // MARK: Editing

    func rotate(clockwise: Bool) { if let e = editor { e.turn(clockwise: clockwise) } else if let i = index { library.turn(i, clockwise: clockwise) } }
    func edit() {
        if library.refusesCard() { return }
        if model.picture?.video == true { host?.say(tr("Videos cannot be edited")); return }
        if model.picture?.vector == true { host?.say(tr("Vector images cannot be edited")); return }
        guard active, !leaving, editor == nil, model.picture?.readable == true else { return }
        if moving { turn += 1; moving = false; art.removeAllAnimations() }
        endSlide()
        bare = false
        openEditor()
        glide()
        showControls()
    }
    /// For the picture that is open now.
    private func openEditor() {
        guard let p = model.picture, p.editable else { model.editor = nil; showEditor(); return }
        let edits: Edits
        do { edits = try Edits.read(p.path) ?? Edits() } catch { host?.say(tr("The edits of %1 were made by a newer Bamboo Pictures", p.name)); model.editor = nil; showEditor(); return }
        ticket?.cancel(); shownKey = ""; earlier = nil
        if art.contents == nil { art.contents = thumbs.cached(p, 1280) ?? thumbs.cached(p, 640) ?? thumbs.cached(p, 320) }
        let scale = window?.backingScaleFactor ?? 2
        let e = EditorModel(p, edits, reader: library.reader, pixels: min(4096, max(1024, Int(max(bounds.width, bounds.height) * scale))))
        e.onImage = { [weak self, weak e] i in guard let self, let e, self.editor === e else { return }; self.art.contents = i; self.art.backgroundColor = nil; self.under.isHidden = true; self.sharp = true }
        e.onShape = { [weak self, weak e] moves in
            guard let self, let e, self.editor === e else { return }
            if moves { self.free = false; self.shift = .zero; self.glide() } else { self.arrange() }
            self.marks.needsDisplay = true
            self.window?.invalidateCursorRects(for: self.marks)
        }
        e.onSay = { [weak self] t in self?.host?.say(t) }
        e.onProblem = { [weak self] t in self?.host?.say(t); self?.endEditing() }
        free = false; shift = .zero
        model.editor = e
        showEditor()
    }
    private func showEditor() {
        editPanel?.removeFromSuperview()
        editPanel = nil
        marks.editor = editor
        marks.isHidden = editor == nil
        let night = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        grey.backgroundColor = CGColor(gray: night ? 0.17 : 0.72, alpha: 1)
        grey.opacity = editor == nil ? 0 : 1
        guard let e = editor else { return }
        let v = NSHostingView(rootView: EditorPanel(model: e, library: library, done: { [weak self] in self?.endEditing() }, export: { [weak self] in self?.exportEdited() }).neutral())
        v.sizingOptions = []
        v.safeAreaRegions = []
        v.frame = CGRect(x: 0, y: 0, width: Self.sideWidth, height: bounds.height)
        v.autoresizingMask = [.width, .height]
        editSide.addSubview(v)
        editPanel = v
    }
    /// Writes what was changed. The picture stays on the screen as it was left until the index knows the new one.
    private func keepEdits(then: (() -> Void)? = nil) {
        guard let e = editor, e.changed else { then?(); return }
        let p = e.picture
        if var q = model.picture, q.id == p.id { let s = e.edits.result(e.size); q.width = Int(s.width); q.height = Int(s.height); model.picture = q; waiting = p.edited }
        library.setEdits(p, e.edits) { [weak self] problem in
            if let problem { self?.host?.say(problem) }
            if let self, self.waiting != nil, self.pictureId == p.id { self.waiting = nil; self.follow() }
            if let f = self?.afterEdits { self?.afterEdits = nil; f() }
            then?()
        }
    }
    func endEditing(moves: Bool = true) {
        guard let e = editor else { return }
        if e.before { e.before = false }
        e.mode = .light
        keepEdits()
        model.editor = nil
        side.isHidden = false
        free = false; shift = .zero
        // The panel goes with its picture still in it.
        let old = editPanel
        editPanel = nil
        showEditor()
        if moves { glide(); showControls() }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { old?.removeFromSuperview() }
        if waiting == nil { load() }
    }
    /// An export is made from what is on the disk.
    private func exportEdited() {
        guard let e = editor else { return }
        let id = e.picture.id
        endEditing()
        func go() { if let i = library.index(of: id) { host?.make(.export, i) } }
        if waiting == nil { go() } else { afterEdits = go }
    }
    private var afterEdits: (() -> Void)?
    func toggleFilm() { let on = bare || !library.settings.viewerFilm; if bare { bare = false; showControls() }; library.setViewerFilm(on) }
    /// The picture is in that place too, so it goes into its tile there.
    func show(_ place: String) { library.show(place); close() }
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
        let tight = model.plays && model.tight
        HStack(spacing: tight ? 1 : 4) {
            if model.plays {
                FilmControls(film: viewer.video, tight: tight)
                Rectangle().fill(.primary.opacity(0.25)).frame(width: 1, height: 22).padding(.horizontal, tight ? 3 : 8)
            }
            RoundButton(symbol: "chevron.left", help: tr("Previous")) { viewer.step(-1) }.disabled(model.index == 0)
            RoundButton(symbol: "chevron.right", help: tr("Next")) { viewer.step(1) }.disabled(model.index + 1 >= model.count)
            if !guest { RoundButton(symbol: model.picture?.starred == true ? "star.fill" : "star", help: model.picture?.starred == true ? tr("Remove Star") : tr("Star")) { library.star(viewer.index) } }
            if model.editor == nil {
                RoundButton(symbol: "info", help: tr("Details"), on: model.details) { viewer.toggleDetails() }
                RoundButton(symbol: "film", help: tr("Film Strip"), on: library.settings.viewerFilm) { viewer.toggleFilm() }
                if model.picture?.video == true, !tight { RoundButton(symbol: "arrow.up.forward.app", help: tr("Open in Another App")) { if let i = viewer.index { viewer.host?.outsideMenu(i) { viewer.video.pause() }.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) } } }
                if !library.cardShown {
                if model.picture?.video != true && model.picture?.vector != true {
                RoundButton(symbol: "rotate.right", help: tr("Rotate Right")) { viewer.rotate(clockwise: true) }
                RoundButton(symbol: "slider.horizontal.3", help: tr("Edit")) { viewer.edit() }.disabled(model.picture?.readable != true)
                }
                RoundButton(symbol: "trash", help: tr("Move to Trash")) { viewer.host?.trash(viewer.index) }
                }
                if !guest { AlbumMenu(library: library, target: { viewer.index }, small: tight).padding(.horizontal, tight ? 0 : 8) }
            }
        }
        .padding(5)
        .glassEffect(.regular, in: Capsule())
    }
}
