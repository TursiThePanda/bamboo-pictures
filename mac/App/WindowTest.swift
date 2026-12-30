#if TESTING
import AppKit
import AVFoundation
import MapKit

/// Drives the real window with real events and writes pictures of it. The window stays invisible and never takes
/// the keyboard, so it can run while somebody works. Started by build.sh --test.
@MainActor
final class WindowTest {
    private let m: MainWindow, reader: DecoderClient, out: URL
    private var bad = 0, good = 0, log = ""
    private var l: Library { m.library }
    init(_ m: MainWindow, _ reader: DecoderClient, _ out: String) { self.m = m; self.reader = reader; self.out = URL(fileURLWithPath: out) }

    func start() {
        m.window.setContentSize(CGSize(width: 1280, height: 800))
        m.window.alphaValue = 0
        m.window.ignoresMouseEvents = true
        m.window.orderBack(nil)
        Task { await run(); finish() }
    }
    private func finish() {
        log += bad == 0 ? "ALL PASSED (\(good) checks)\n" : "FAILED \(bad) of \(bad + good)\n"
        try? log.write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
    private func check(_ ok: Bool, _ what: String) { if ok { good += 1 } else { bad += 1; log += "FAIL \(what)\n" } }
    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private func until(_ what: String, _ s: Double = 15, _ ok: () -> Bool) async {
        let end = Date().addingTimeInterval(s)
        while !ok() && Date() < end { await wait(0.03) }
        check(ok(), what)
    }
    /// How often the picture was seen in a frame of another shape, and how often the frame changed.
    private func stretched(_ v: ViewerView, _ work: () -> Void, done: () -> Bool) async -> (Int, Int) {
        var bad = 0, changes = 0, last = v.shownFrame.size
        func look() {
            guard let i = v.showing, v.shownFrame.height > 0 else { bad += 1; return }
            let f = v.shownFrame.size
            if abs(f.width / f.height / (Double(i.width) / Double(i.height)) - 1) > 0.02 { bad += 1 }
            if abs(f.width - last.width) > 1 || abs(f.height - last.height) > 1 { changes += 1; last = f }
        }
        work()
        let end = Date().addingTimeInterval(8)
        while !done() && Date() < end { v.layoutSubtreeIfNeeded(); look(); await wait(0.003) }
        for _ in 0..<60 { v.layoutSubtreeIfNeeded(); look(); await wait(0.005) }
        return (bad, changes)
    }
    private func picture(_ name: String) async {
        await wait(0.6)
        guard let v = m.window.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
    }
    private func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ mods: NSEvent.ModifierFlags = []) {
        let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: m.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        m.window.sendEvent(e)
    }
    private func click(_ view: NSView, _ p: CGPoint, _ mods: NSEvent.ModifierFlags = []) { let q = view.convert(p, to: nil); mouse(.leftMouseDown, q, mods); mouse(.leftMouseUp, q, mods) }
    private func key(_ c: String, _ code: UInt16 = 0, _ mods: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: m.window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
        if mods.contains(.command) { if !(NSApp.mainMenu?.performKeyEquivalent(with: e) ?? false) { m.window.sendEvent(e) } } else { m.window.sendEvent(e) }
    }
    private let right = String(UnicodeScalar(NSRightArrowFunctionKey)!), left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
    private func middle(_ i: Int) -> CGPoint { let r = l.layout.rects[i]; return CGPoint(x: r.midX, y: r.midY) }
    private var pressedClose: NSButton? { m.window.standardWindowButton(.closeButton) }

    private func run() async {
        let g = m.gallery, v = m.viewer, c = g.canvas!
        await until("pictures are read", 60) { !l.scanning && l.total > 0 }
        if ProcessInfo.processInfo.environment["BAMBOO_SHOTS"] != nil { await shots(); return }
        if Words.shared.language != "en" { await language(); return }
        if ProcessInfo.processInfo.environment["BAMBOO_ONLY"] == "edits" { await editing(); return }
        if ProcessInfo.processInfo.environment["BAMBOO_ONLY"] == "removal" { Removal.now(); return }     // of a copy of this app
        if ProcessInfo.processInfo.environment["BAMBOO_ONLY"] == "import" { await importing(); return }
        if ProcessInfo.processInfo.environment["BAMBOO_ONLY"] == "card" { await realCard(); return }
        if ProcessInfo.processInfo.environment["BAMBOO_ONLY"] == "formats" { await drawings(); return }
        if ProcessInfo.processInfo.environment["BAMBOO_ONLY"] == "colours" { await colours(); return }
        if ProcessInfo.processInfo.environment["BAMBOO_ONLY"] == "films" { await filming(); return }
        let probe = out.appendingPathComponent("probe.txt")
        try? "x".write(to: probe, atomically: true, encoding: .utf8)
        check(reader.sandboxed(probe.path), "the decoder cannot open files itself")
        check(l.count > 20, "enough pictures: \(l.count)")
        // Each kind of picture is read by the decoder.
        for kind in ["jpg", "png", "gif", "bmp", "tiff", "heic", "avif", "webp", "jxl"] {
            guard let i = (0..<l.count).first(where: { (l.picture($0)!.name as NSString).pathExtension == kind }) else { check(false, "no sample of \(kind)"); continue }
            let p = l.picture(i)!
            var image: CGImage?, done = false
            _ = m.thumbs.load(p, 320) { image = $0; done = true }
            await until("answer for \(kind)") { done }
            check(p.readable && image != nil && abs(Double(image!.width) / Double(image!.height) - p.aspect) < 0.03, "\(kind) is read")
        }
        await picture("tiles")
        do {    // the window buttons, and that the toolbar behind them takes no clicks from what lies under it
            let h = m.window.frame.height, f = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { b in let v = m.window.standardWindowButton(b)!; return v.convert(v.bounds, to: nil) }
            check(f[0].minX == h - f[0].maxY && f[0].minX > 15 && abs(h - f[0].midY - 26) < 1, "the window buttons are where macOS puts them: \(f[0].minX) \(h - f[0].maxY)")
            let r = l.layout.rects[0]; click(c, CGPoint(x: r.midX, y: 24)); await until("a click at the top opens the picture") { v.active && !v.moving }
            await wait(0.4); let b = v.bars[0].frame; check(b.minX > f[2].maxX + 8 && abs(b.midY - 26) < 1, "the back button of the viewer is in line with them: \(b)"); let title = v.bars[2].frame; check(abs(title.midX - v.area.midX) < 1 && abs(title.midY - 26) < 1 && title.minY >= 10 && title.minX > b.maxX, "the name is in the middle and not at the edge: \(title)"); if CGPreflightScreenCaptureAccess() { m.window.alphaValue = 1; await shot("viewer-buttons", 0.2); m.window.alphaValue = 0 }
            click(v, CGPoint(x: b.minX + 20, y: b.midY)); await until("the back button works") { !v.active }; await wait(0.3)
        }
        await l.setGroupForTest(.month); await picture("tiles-month")
        for mode in [TileLayout.Mode.squares, .list, .film] { l.setMode(mode); await picture("\(mode.rawValue)") }
        let scanItem = PlaceMenu.items("folder:" + l.roots[0], l, m.state).compactMap { $0 }.first { $0.title == "Scan Folder" }
        do {    // every item of the menus has an icon
            func bare(_ m: NSMenu) -> [String] { m.items.flatMap { i in (i.isSeparatorItem || i.image != nil ? [] : [i.title]) + (i.submenu.map(bare) ?? []) } }
            let id = l.createAlbum("Icons", parent: 0), folder = NSMenu(); for k in ["album:\(id)", "folder:" + l.roots[0]] { for i in PlaceMenu.items(k, l, m.state).compactMap({ $0 }) { folder.addItem(ActionItem(i.title, i.symbol, i.run)) } }
            check(bare(m.menu(for: 0)).isEmpty && bare(folder).isEmpty && folder.items.count > 8, "every item has an icon: \(bare(m.menu(for: 0)) + bare(folder))"); l.deleteAlbum(id)
        }
        await until("ready") { !l.scanning }; scanItem?.run(); await until("one folder is scanned") { m.state.note.hasPrefix("No new pictures in") }
        l.setMode(.tiles); l.setGroup(.folder); check(l.layout.headings.count > 1, "groups by folder")
        do { // where the folder is, the nearest one stays when there is no room
            let p = ["Photos", "Family", "Zoo"], f = TileCanvas.line; check(f("3 pictures", p, 900) == "3 pictures  ·  Photos › Family › Zoo", f("3 pictures", p, 900)); check(f("3 pictures", p, 150).hasSuffix("  ·  … › Zoo"), f("3 pictures", p, 150)); check(f("3 pictures", [], 900) == "3 pictures", "no place")
        }
        await picture("tiles-folder")
        do { // the title of a group stays at the top until the next one comes
            let g = m.gallery, size = l.input.size; l.setTileSize(2.4); await wait(0.2)
            func scroll(_ y: Double) async { g.pane.contentView.scroll(to: CGPoint(x: 0, y: y)); await wait(0.1) }
            func said() -> String { g.sticky.title.string as? String ?? "" }
            await scroll(0); let h = l.layout.headings; check(g.sticky.isHidden, "at the start each title is in its place")
            await scroll(h[0].pos + 60); check(!g.sticky.isHidden && g.sticky.frame.minY == 0 && said() == l.headingName(h[0]), "the title stays: \(said())"); await picture("sticky")
            check(g.sticky.title.superlayer!.convert(g.sticky.title.frame.origin, to: g.sticky.layer!).y == (g.sticky.layer!.contentsAreFlipped() ? 8 : 4) && g.sticky.title.superlayer!.contentsAreFlipped(), "the title stands where the usual one does")
            let under = CGPoint(x: 200, y: g.pane.contentView.bounds.minY + 16); check(g.canvas.index(at: under) == nil && l.layout.index(at: under) != nil, "a click on it does not reach the picture under it")
            await scroll(h[1].pos - 8 - 16); check(g.sticky.frame.minY == -16 && said() == l.headingName(h[0]), "the next one pushes it: \(g.sticky.frame)"); await picture("sticky-push")
            await scroll(h[1].pos); check(g.sticky.frame.minY == 0 && said() == l.headingName(h[1]), "and takes its place: \(said())")
            g.reveal(0, centre: false); await wait(0.1); check(!g.canvas.isHidden && l.layout.rects[0].minY >= g.pane.contentView.bounds.minY + (g.sticky.isHidden ? 0 : g.sticky.frame.maxY), "the arrow keys do not hide a picture under it")
            l.setGroup(.none); await scroll(200); check(g.sticky.isHidden, "without groups there is none"); await scroll(0); l.setTileSize(size)
        }
        do {    // hiding a part of the panel
            l.hideSection("albums", true); m.state.hiddenOpen = true; check(l.settings.hiddenSections == ["albums"], "the albums are hidden"); l.hideSection("folders", true); await picture("panel-hidden")
            l.hideSection("folders", false); let k = l.folderRows[0].key; PlaceMenu.items(k, l, m.state).compactMap { $0 }.first { $0.title == "Hide" }?.run()
            check(!l.folderRows.contains { $0.key == k } && l.hiddenRows.map(\.key) == ["albums", k] && l.count > 0, "one folder can be hidden, its pictures stay"); await picture("folder-hidden"); l.hideSection(k, false); check(l.folderRows.first?.key == k, "and comes back")
            m.state.newAlbum(); check(l.settings.hiddenSections.isEmpty, "a new album brings the albums back"); m.state.naming = nil; m.state.hiddenOpen = false; await wait(0.2)
        }
        do {    // the edge of the panel
            let e = m.edge
            func mouse(_ t: NSEvent.EventType, _ x: Double, _ n: Int = 1) -> NSEvent { NSEvent.mouseEvent(with: t, location: CGPoint(x: x, y: 300), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: m.window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)! }
            func pull(_ by: Double) async { let x = m.panelWidth; e.mouseDown(with: mouse(.leftMouseDown, x)); e.mouseDragged(with: mouse(.leftMouseDragged, x + by)); e.mouseUp(with: mouse(.leftMouseUp, x + by)); await wait(0.15) }
            check(m.window.contentView!.hitTest(CGPoint(x: 232, y: 300)) === e, "the edge can be taken")
            await pull(100); check(m.panelWidth == 332 && m.gallery.frame.minX == 332 && l.selection.isEmpty, "it makes the panel wider: \(m.panelWidth) \(m.gallery.frame.minX)"); await picture("panel-wide")
            await pull(900); check(m.panelWidth == 480, "but not too wide"); m.window.setContentSize(CGSize(width: 800, height: 800)); await wait(0.2); check(m.panelWidth == 320, "a small window keeps room for the pictures: \(m.panelWidth)")
            m.window.setContentSize(CGSize(width: 1280, height: 800)); await wait(0.2); check(m.panelWidth == 480, "the width comes back"); await pull(-470); check(m.panelWidth == 180, "nor too narrow"); await picture("panel-narrow")
            e.mouseDown(with: mouse(.leftMouseDown, 180, 2)); await wait(0.15); check(m.panelWidth == 232 && m.gallery.frame.minX == 232, "a double click brings the usual width back")
        }
        g.setGap(0); await picture("no-gaps"); check(l.margin == 0, "gap 0 goes to the edge")
        g.setGap(6)

        // Selecting
        check(g.pane.contentView.bounds.minY == 0, "at the start")
        click(c, middle(1), .command); check(l.selection.count == 1, "⌘ click selects")
        click(c, middle(4), .shift); check(l.selection.count == 4, "⇧ click selects to there: \(l.selection.count)")
        click(c, middle(2)); check(l.selection.count == 3, "a click takes one out while selecting")
        await picture("selected")
        // The menu sends ⌘A to the key window, which this one never is.
        check(NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.first { $0.keyEquivalent == "a" }?.action == #selector(NSResponder.selectAll(_:)), "⌘A is in the menu")
        m.window.firstResponder?.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil); check(l.selection.count == l.count, "⌘A selects all: \(l.selection.count)")
        key("\u{1b}", 53); check(l.selection.isEmpty, "Esc clears")

        // Moving the window, and that its hidden title bar takes no clicks
        func hit(_ x: Double, _ y: Double) -> NSView? { m.window.contentView!.superview!.hitTest(CGPoint(x: x, y: m.window.frame.height - y)) }
        check(hit(150, 20) is DragStrip && hit(800, 5) is DragStrip, "the window can be moved")
        check(hit(800, 24) === c, "the top row of pictures takes clicks: \(String(describing: hit(800, 24)))")

        // How the window looks for real: put behind all other windows for a moment and taken by the system.
        if CGPreflightScreenCaptureAccess() {
            // A picture behind the window, so the glass has something to show and does not depend on the desktop.
            let behind = NSWindow(contentRect: m.window.frame.insetBy(dx: -40, dy: -40), styleMask: .borderless, backing: .buffered, defer: false)
            behind.isReleasedWhenClosed = false
            let scene = NSImageView(); scene.image = NSImage(contentsOfFile: l.picture(1)!.path); scene.imageScaling = .scaleAxesIndependently; behind.contentView = scene
            m.window.alphaValue = 1; m.window.orderBack(nil); behind.order(.below, relativeTo: m.window.windowNumber)
            defer { behind.close() }
            // A picture of one window leaves out what is behind it. With BAMBOO_FRONT=1 the window comes to the front for a few seconds.
            if ProcessInfo.processInfo.environment["BAMBOO_FRONT"] != nil {
                behind.level = .floating; m.window.level = .floating; behind.orderFrontRegardless(); m.window.orderFrontRegardless()
                for white in [false, true] {
                    if white { scene.image = nil; behind.backgroundColor = .white }
                    for look in ["dark", "light"] {
                        l.setTheme(look); await front("glass-\(look)\(white ? "-white" : "")")
                        l.setMode(.list); await front("glass-list-\(look)\(white ? "-white" : "")"); l.setMode(.tiles)
                    }
                }
                scene.image = NSImage(contentsOfFile: l.picture(1)!.path)
                for g in [0, 0.3, 1] { l.setGlass(g); for look in ["dark", "light"] { l.setTheme(look); await front("glass-\(Int(g * 100))-\(look)") } }
                l.setGlass(0.6); l.setTheme("dark"); scene.image = NSImage(contentsOfFile: l.picture(1)!.path); behind.level = .normal; m.window.level = .normal
                m.window.orderBack(nil); behind.order(.below, relativeTo: m.window.windowNumber)
            }
            l.toggle(1, range: false); await shot("real-selected"); l.clearSelection()
            l.setTheme("light"); await shot("real-light"); l.setTheme("dark")
            m.viewer.open(5); await wait(0.1); await shot("real-opening", 0); await wait(1); m.viewer.toggleDetails(); await wait(0.1); await shot("real-details-moving", 0); m.viewer.toggleFilm(); await shot("real-viewer", 1.2); m.viewer.zoom(by: 3, at: CGPoint(x: 400, y: 300)); await shot("real-viewer-zoomed"); m.viewer.zoom(by: 0.1, at: .zero)
            l.setTheme("light"); await shot("real-viewer-light"); m.viewer.toggleFilm(); l.setTheme("system")
            m.viewer.close(); await shot("real-closing", 0.05); await until("closed") { !v.active }
            // As on the full screen, without going there
            let note = Notification(name: NSWindow.willEnterFullScreenNotification)
            m.windowWillEnterFullScreen(note); check(m.frosts.allSatisfy { $0.veiled == 1 } && !m.onBlack, "the full screen is solid")
            await shot("full-dark"); l.setTheme("light"); await shot("full-light")
            m.viewer.open(5); await wait(0.6); check(m.onBlack, "an open picture lies on black there"); m.viewer.toggleFilm(); m.viewer.toggleDetails(); await shot("full-viewer-light", 1); m.viewer.toggleFilm(); m.viewer.toggleDetails(); await wait(0.4)
            m.viewer.close(); await until("closed") { !v.active }; await wait(0.2); check(!m.onBlack, "and the tiles do not"); m.windowDidExitFullScreen(note)
            check(m.frosts.allSatisfy { $0.veiled < 0.5 }, "in a window the glass is back"); l.setTheme("system")
            m.window.alphaValue = 0
        } else { log += "no permission for real pictures of the window\n" }

        l.setPictureSize("fill")
        // Opening from a tile
        let i = 2, id = l.picture(i)!.id
        click(c, middle(i))
        check(v.active && v.moving, "a click opens")
        await wait(0.12); await grab("opening")
        await until("opened") { !v.moving && v.sharp }
        await wait(0.4)
        check(v.controls && g.isHidden, "the controls are there, the tiles are away")
        await picture("viewer")
        check(hit(104, 14).map { $0.isDescendant(of: v) && $0 !== v } ?? false, "Back takes clicks: \(String(describing: hit(104, 14)))")
        check(hit(400, 24) === v && hit(640, 4) is DragStrip, "the picture takes clicks at the top")
        click(v, CGPoint(x: 640, y: 400)); check(v.bare, "a click hides the controls")
        await picture("viewer-bare")
        click(v, CGPoint(x: 640, y: 400)); check(!v.bare, "the second brings them back")
        key("i"); await wait(0.3); check(v.model.details, "I shows details"); await wait(0.4); await picture("viewer-details")
        check(v.side.frame.maxX == v.bounds.maxX && v.pictureFrame.maxX <= v.side.frame.minX + 0.5, "the details are at the right, the picture beside them: \(v.side.frame) \(v.pictureFrame)")
        click(v, CGPoint(x: 1150, y: 700)); check(!v.bare, "a click in the details hides nothing")
        click(v, CGPoint(x: 300, y: 400)); check(v.bare && v.area.width == v.bounds.width, "a click on the picture hides the details too"); click(v, CGPoint(x: 300, y: 400)); check(v.model.details && v.area.width < v.bounds.width, "and brings them back")
        let menu = m.menu(for: v.index!); check(menu.items.map(\.title).contains("Hide Details") && !menu.items.map(\.title).contains("Open"), "the open picture has a menu: \(menu.items.map(\.title))")
        check(v.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: 300, y: 300), modifierFlags: [], timestamp: 0, windowNumber: m.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) != nil, "a right click asks for it")
        key("f"); await wait(0.8); await picture("viewer-film")
        check(l.settings.viewerFilm && v.area.height == v.bounds.height - ViewerFilm.tall && v.film.places.rects.count == l.count, "F shows the film strip")
        let small = v.film.middle(i + 1); click(v.film, small); check(v.index == i + 1 && v.film.current == i + 1, "a click in it opens that picture: \(String(describing: v.index))"); key(left, 123)
        key("f"); await wait(0.5); check(!l.settings.viewerFilm && v.area.height == v.bounds.height && !v.film.on, "and F hides it")
        key("\u{1b}", 53); check(!v.model.details && v.active, "Esc closes the details first")
        key("s"); check(l.starredCount == 1 && v.model.picture?.starred == true, "S gives a star")
        key("+"); check(v.zoom == 1.5, "+ zooms"); await wait(0.3)
        let f = v.pictureFrame; v.zoom(by: 2, at: CGPoint(x: 200, y: 200))
        let q = v.pictureFrame; check(v.zoom == 3 && abs((200 - f.minX) / f.width - (200 - q.minX) / q.width) < 0.01, "zoom keeps the point under the pointer")
        key("0"); check(v.zoom == 1, "0 fits")
        let px = Double(v.model.picture!.width), dots = m.window.backingScaleFactor
        key("1"); await wait(0.6); check(l.settings.pictureSize == "actual" && abs(v.pictureFrame.width * dots - px) < 0.01, "1 shows the actual size: \(v.pictureFrame.width * dots) of \(px)"); await picture("viewer-actual")
        key(right, 124); key(left, 123); check(abs(v.pictureFrame.width * dots - px) < 0.01, "also after going on and back")
        key("1"); await wait(0.5)
        do { // the size from the menu
            let i = v.index!; func sizes() -> [NSMenuItem] { m.menu(for: i).items.filter { ["Fit in the Window", "Fill the Window", "Actual Size"].contains($0.title) } }
            func pick(_ t: String) async { let n = sizes().first { $0.title == t }!; _ = n.target!.perform(n.action!); await wait(0.5) }
            for (t, s) in [("Fill the Window", "fill"), ("Actual Size", "actual"), ("Fit in the Window", "fit")] { await pick(t); check(l.settings.pictureSize == s && abs(v.zoom - v.home) < 0.001 && sizes().filter { $0.state == .on }.map(\.title) == [t], "\(t) from the menu") }
            v.zoom(by: 3, at: CGPoint(x: 200, y: 200)); let by = v.zoom; await pick("Fit in the Window"); check(by > v.home && abs(v.zoom - v.home) < 0.001, "the same again takes back a zoom by hand")
        }
        // A small and a large window for the same picture: whole in both, never larger than it is.
        let whole = v.pictureFrame.width * dots; check(l.settings.pictureSize == "fit" && whole <= px + 0.01 && v.pictureFrame.height <= v.area.height + 0.5, "1 again fits: \(whole) of \(px)"); await picture("viewer-fit")
        check(abs(whole - min(px, v.area.width * dots, v.area.height * dots * v.model.picture!.aspect)) < 0.5, "as large as it can be without being enlarged")
        do {
        let high = (0..<l.count).first { l.picture($0)!.height > 1100 } ?? i; check(high != i, "a sample higher than the small window")
        v.step(high - i); m.window.setContentSize(CGSize(width: 760, height: 480)); await wait(0.3); let px = Double(v.model.picture!.width)
        let less = min(px, v.area.width * dots, v.area.height * dots * v.model.picture!.aspect); check(abs(v.pictureFrame.width * dots - less) < 0.5 && less < px, "a picture larger than the window is shown whole: \(v.pictureFrame.width * dots) of \(px)")
        await picture("viewer-fit-high"); v.step(i - high); m.window.setContentSize(CGSize(width: 1280, height: 800)); l.setPictureSize("fill"); await wait(0.5); check(v.zoom == 1, "fill enlarges it")
        }
        func wheel(_ n: Int32, _ mods: CGEventFlags = []) {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: n, wheel2: 0, wheel3: 0)!
            e.flags = mods
            v.scrollWheel(with: NSEvent(cgEvent: e)!)
        }
        wheel(-1); check(v.index == i + 1 && v.zoom == 1, "the wheel goes to the next picture"); wheel(1); check(v.index == i, "and back")
        wheel(2, .maskControl); check(v.zoom > 1.05 && v.index == i, "⌃ and the wheel zooms: \(v.zoom)"); key("0")
        l.setWheel("zoom"); wheel(2); check(v.zoom > 1.05 && v.index == i, "or the wheel alone, as Settings say"); key("0"); l.setWheel("step")
        key(right, 124); check(v.index == i + 1, "→ next"); key(left, 123); check(v.index == i && l.picture(v.index!)!.id == id, "← back")
        await wait(0.3); key(right, 124); check(v.sliding, "the next picture comes from the side"); await wait(0.5); check(!v.sliding, "and stops"); key(left, 123); await wait(0.5)
        if let k = (0..<l.count - 3).first(where: { k in (k...k + 3).allSatisfy { l.picture($0)!.readable } }) {
            v.show(k); await wait(1)
            func fingers(_ dx: Int, _ dy: Int, _ phase: Int64) {    // 1 began, 2 changed, 4 ended
                let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)!
                e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                e.setIntegerValueField(CGEventField(rawValue: 99)!, value: phase)
                v.scrollWheel(with: NSEvent(cgEvent: e)!)
            }
            key(right, 124); check(v.drawn >= 2 && v.sliding, "both pictures are drawn while they move: \(v.drawn)"); await wait(0.04)
            if CGPreflightScreenCaptureAccess() { m.window.alphaValue = 1; await shot("sliding", 0); m.window.alphaValue = 0 }
            await wait(0.6); check(v.drawn == 1 && v.sharp, "then only the open one, sharp"); key(left, 123); await wait(0.6)
            fingers(0, 0, 1); for _ in 0..<10 { fingers(-20, 0, 2); await wait(0.01) }
            check(abs(v.pull + 200) < 1 && v.index == k && v.drawn >= 2, "the picture follows the fingers: \(v.pull) \(v.drawn)")
            if CGPreflightScreenCaptureAccess() { m.window.alphaValue = 1; await shot("pulled", 0.1); m.window.alphaValue = 0 }
            await wait(0.2); fingers(0, 0, 4); check(v.index == k, "a short pull that rests goes back"); await wait(0.5); check(v.pull == 0 && !v.sliding, "to its place")
            fingers(0, 0, 1); for _ in 0..<5 { fingers(-40, 0, 2); await wait(0.01) }; fingers(0, 0, 4); check(v.index == k + 1 && v.sliding, "a flick goes to the next")
            await wait(0.06); fingers(0, 0, 1); for _ in 0..<5 { fingers(-40, 0, 2); await wait(0.01) }; fingers(0, 0, 4); check(v.index == k + 2, "a second flick on the way goes one further: \(v.index ?? -1)"); await wait(0.5); check(v.pull == 0 && !v.sliding && v.drawn == 1, "all stops")
        } else { check(false, "good pictures beside each other") }
        l.setSlides(false); key(right, 124); check(!v.sliding, "Settings turn it off"); l.setSlides(true)
        v.close(); await until("closed again") { !v.active }; v.open(i); await wait(0.6)
        for _ in 0..<5 { key(right, 124) }
        await wait(0.3)
        check(g.isHidden && c.drawn > 6, "the tiles wait behind the viewer: \(c.drawn)")
        key("\u{1b}", 53); await wait(0.1); check(v.active && !g.isHidden && c.drawn > 6, "and are there while it closes: \(c.drawn)"); await grab("closing")
        await until("closed") { !v.active }
        check(!g.isHidden && g.current == i + 5 && g.opened == nil, "back at the picture that was open last")
        await wait(0.5)
        check(m.window.firstResponder === c, "the tiles have the keyboard")
        // Closing in the middle of opening
        click(c, middle(0)); await wait(0.05); key("\u{1b}", 53)
        await until("closed at once") { !v.active }
        await wait(0.4); check(!g.isHidden && g.alphaValue == 1, "the tiles are back")

        // Keyboard in the tiles
        key(right, 124); key(right, 124); key(down, 125); check(g.keys && g.current > 1, "arrows move")
        await picture("cursor")
        key("\r", 36); await until("Return opens") { v.active && !v.moving }
        key("\u{1b}", 53); await until("and closes") { !v.active }

        // Size of tiles
        let size = l.input.size
        g.resizeTiles(1.3, at: CGPoint(x: 300, y: 300)); check(l.input.size > size, "pinch makes tiles larger")
        l.setTileSize(1)
        l.setMode(.list); let low = l.layout.rects[1].height
        g.resizeTiles(2.5, at: CGPoint(x: 300, y: 200)); check(l.layout.rects[1].height > low * 2 && l.input.size == 1, "pinch makes the rows of the list larger"); await picture("list-large")
        l.setRowSize(1); l.setMode(.tiles)
        let old = try? JSONDecoder().decode(Library.Settings.self, from: Data(#"{"gap": 9, "theme": "dark"}"#.utf8)); check(old?.gap == 9 && old?.theme == "dark" && old?.wheel == "step", "settings of an older version are kept")
        let far = l.count - 5
        g.reveal(far, centre: true); let before = g.canvas.convert(middle(far), to: g)
        g.resizeTiles(1.25, at: before); let after = g.canvas.convert(middle(far), to: g)
        check(abs(after.y - before.y) < 120, "the picture under the pointer stays: \(before.y) \(after.y)")
        l.setTileSize(1)

        // Albums, search
        l.toggle(0, range: false); l.toggle(2, range: false)
        m.state.newAlbum(for: .selection); m.state.naming?.text = "Mountains"; await wait(0.4); await picture("naming")
        m.state.endNaming(true, l)
        let a = l.albumTree.first?.album ?? 0
        check(l.albumTree.first?.count == 2 && l.selection.isEmpty, "a new album takes the selection")
        _ = l.createAlbum("Tatras", parent: a)
        l.scope = "album:\(a)"; check(l.count == 2, "the album shows its pictures"); await picture("album")
        l.scope = "all"; l.search = "nothing like this"; check(l.count == 0, "search"); await picture("nothing")
        l.search = ""
        l.scope = "folder:" + l.roots[0]; let deep = l.count
        l.setSubfolders(false); check(l.count < deep && l.folderRows.first?.count == l.count, "a folder without its subfolders: \(deep) \(l.count)"); await picture("no-subfolders")
        if CGPreflightScreenCaptureAccess() { m.window.alphaValue = 1; await shot("real-no-subfolders"); m.state.albumsOpen = false; await shot("real-albums-closed"); m.state.albumsOpen = true; m.window.alphaValue = 0 }
        l.setSubfolders(true); check(l.count == deep && l.folderRows.first?.count == deep, "and with them again"); l.scope = "all"
        l.setSort(.name); check(l.count > 0 && l.picture(0)!.name.localizedStandardCompare(l.picture(l.count - 1)!.name) != .orderedDescending, "sorted by name"); l.setSort(.modified); l.setMode(.list); await picture("list-modified"); l.setMode(.tiles); l.setSort(.taken)
        l.scope = "all"; let everything = l.count; l.filter.shape = "portrait"; check(l.count > 0 && l.count < everything && l.limits.active == 1, "only portraits: \(l.count) of \(everything)")
        l.filter.from = "20"; check(l.limits.wrong == ["from"] && l.limits.active == 1, "half a date is marked and hides nothing"); await picture("filter-on")
        if CGPreflightScreenCaptureAccess() {
            m.window.alphaValue = 1; m.state.filtering = true; await wait(0.6)
            if let pop = NSApp.windows.first(where: { $0 !== m.window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) { await shot("real-filters", 0.3, pop) } else { check(false, "the filters open") }
            m.state.filtering = false; await wait(0.4); m.window.alphaValue = 0
        }
        l.filter = Filter(); check(l.count == everything, "and all again")
        await albums(a)
        // Settings
        let w = m.settings
        w.window.alphaValue = 0
        m.state.openSettings(); check(w.window.isVisible, "Settings opens a window"); await wait(0.5)
        w.window.orderBack(nil)
        let tall = w.window.frame.height
        w.window.alphaValue = 1; await shot("settings-view", 0.3, w.window); w.select(1)
        var heights: [Double] = []; for _ in 0..<30 { heights.append(w.window.frame.height); await wait(0.02) }
        check(Set(heights.filter { abs($0 - heights[0]) > 2 && abs($0 - w.window.frame.height) > 2 }).count >= 3, "the height changes smoothly: \(heights)"); await shot("settings-folders", 0.8, w.window)
        w.select(2); await until("small pictures take some room") { m.thumbs.bytes > 0 }; await shot("settings-storage", 0.8, w.window)
        // Only those of the added folders are made ahead
        do {
            let roots = l.roots, whole = l.present.count; roots.forEach(l.removeFolder); await wait(0.3); check(whole > 0 && l.present.isEmpty && !l.all.isEmpty, "a removed folder is not prepared: \(l.present.count) of \(l.all.count)")
            roots.forEach { l.addFolder(URL(fileURLWithPath: $0)) }; await until("the folder is back", 30) { !l.scanning && l.present.count == whole }
        }
        // Made before anybody asks for them
        let ready = l.present.filter(\.readable), lacks = ready.filter { !m.thumbs.has($0, Thumbs.usual) }.count, began = Date()
        m.thumbs.prepare(l.present); await until("the small pictures are prepared", 60) { m.thumbs.progress == nil && ready.allSatisfy { m.thumbs.has($0, Thumbs.usual) } }
        for p in ready where !m.thumbs.has(p, Thumbs.usual) { print("not prepared: \(p.path) \(p.width) × \(p.height), there: \(FileManager.default.fileExists(atPath: p.path)), shut: \(p.shut)") }
        print("prepared \(lacks) of \(ready.count) in \(String(format: "%.1f", -began.timeIntervalSinceNow)) s"); check(lacks > 0, "some were missing before")
        if let p = ready.first(where: { !m.thumbs.has($0, 320) }) {
            var got: CGImage?; _ = m.thumbs.load(p, 320) { got = $0 }; await until("a smaller one is made from it") { got != nil }
            check(got.map { max($0.width, $0.height) == 320 && abs(Double($0.width) / Double($0.height) / p.aspect - 1) < 0.02 } ?? false, "in the right size and shape: \(got.map { "\($0.width) × \($0.height)" } ?? "")")
        }
        if let p = ready.first(where: { !m.thumbs.has($0, 1280) && max($0.width, $0.height) > 1280 }) {
            var sizes: [Int] = []; _ = m.thumbs.load(p, 1280) { if let i = $0 { sizes.append(max(i.width, i.height)) } }; await until("a larger one comes") { sizes.last == 1280 }
            check(sizes == [640, 1280], "and the usual one is shown until then: \(sizes)")
        }
        do { // Reading the folders again does not begin from nothing
            var low = Int.max, seen = 0; let p = ready[0]; for f in [p] { m.thumbs.forget(f) }
            for _ in 0..<5 { m.thumbs.prepare(l.present); for _ in 0..<10 { if let n = m.thumbs.progress { low = min(low, n.done); seen += 1; check(n.of >= ready.count, "of the whole library: \(n)") }; await wait(0.005) } }
            print("progress seen \(seen) times"); check(seen == 0 || low >= ready.count - 1, "it goes on where it was: \(low) of \(ready.count)"); await until("it is made again") { m.thumbs.has(p, Thumbs.usual) && m.thumbs.progress == nil }
            check([0, 3900, 4000, 15_000, 21_189, 1_000_000].map(Thumbs.advised) == [500, 500, 1000, 2000, 5000, 20_000].map { $0 * 1_000_000 }, "the advice follows the number of pictures")
        }
        do { // The most they may take: the ones not used for the longest time go, also while the app runs
            func kept() -> [(String, Date, Int)] {
                let e = FileManager.default.enumerator(at: m.thumbs.folder, includingPropertiesForKeys: nil)!, fm = FileManager.default
                return e.compactMap { $0 as? URL }.filter { $0.lastPathComponent.count == 40 }.compactMap { u in (try? fm.attributesOfItem(atPath: u.path)).map { (u.path, $0[.modificationDate] as! Date, $0[.size] as! Int) } }.sorted { $0.1 > $1.1 }
            }
            let was = kept(), half = m.thumbs.bytes / 2, t = m.thumbs; check(was.contains { $0.1.timeIntervalSinceNow < -86_400 }, "one that nobody has seen is as old as its picture")
            await Task.detached { t.setRoom(half) }.value; let now = kept(), sum = now.map(\.2).reduce(0, +)
            check(!now.isEmpty && now.count < was.count && sum <= half && sum > half / 2, "less room: \(was.count) → \(now.count), \(sum) of \(half)"); check(now.map(\.1).min()! >= was[now.count - 1].1.addingTimeInterval(-1), "the latest stay")
            for p in ready.filter({ max($0.width, $0.height) > 1280 && !$0.video }) { var got = false; _ = t.load(p, 1280) { if let i = $0, max(i.width, i.height) == 1280 { got = true } }; await until("a large one") { got || t.cached(p, 1280) != nil } }
            await until("it is kept while the app runs") { t.bytes <= half }; await Task.detached { t.setRoom(Thumbs.rooms[2]) }.value
            check(Thumbs.allowed(0) == 500_000_000 && Thumbs.allowed(2000) == Thumbs.rooms[2] && Thumbs.allowed(99_999_999) == Thumbs.rooms.last!, "only the sizes of the list")
        }
        do { let t = m.thumbs; Task.detached { t.setRoom(1) }; await wait(0.002) }
        let gone = Date(); m.thumbs.clear(); m.thumbs.prepare(l.present); await wait(0.5)
        do { // Only what is on the screen may come back, and it is newer than the deletion. What is made ahead would be as old as its picture.
            let left = (FileManager.default.enumerator(at: m.thumbs.folder, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }).filter { $0.lastPathComponent.count == 40 }
            let old = left.filter { let a = try! FileManager.default.attributesOfItem(atPath: $0.path); return (a[.creationDate] as! Date) < gone || (a[.modificationDate] as! Date) < gone }
            for u in left { let i = NSImage(contentsOf: u)?.representations.first; print("again: \(i?.pixelsWide ?? 0) × \(i?.pixelsHigh ?? 0), \((try! FileManager.default.attributesOfItem(atPath: u.path)[.creationDate] as! Date).timeIntervalSince(gone)) s after") }
            check(m.thumbs.progress == nil && old.isEmpty && left.count < 30 && FileManager.default.fileExists(atPath: l.data.appendingPathComponent("library.sqlite").path), "the small pictures are deleted, the library is not: \(old.count) old of \(left.count)"); m.thumbs.setRoom(Thumbs.rooms[2])
        }
        let ask = Removal.alert(movable: true); check(ask.buttons[0].keyEquivalent.isEmpty && ask.buttons[1].keyEquivalent == "\r", "Return does not remove the app"); w.window.alphaValue = 0
        let top = w.window.frame.maxY; w.select(0); await wait(0.5); check(w.window.frame.height == tall && abs(w.window.frame.maxY - top) < 1, "and back, the top edge stays: \(w.window.frame.height) of \(tall)"); w.select(1); await wait(0.5)
        check(w.window.frame.width == SettingsWindow.width && tall > 250 && w.window.frame.height != tall, "the window is as tall as the tab: \(tall) \(w.window.frame)")
        check(w.window.title == "Folders", "the window is named after the tab: \(w.window.title)")
        check(m.frosts.allSatisfy { $0.veiled > 0.2 && $0.veiled < 0.5 }, "the glass is veiled a little"); l.setGlass(0); check(m.frosts.allSatisfy { $0.veiled == 1 }, "transparency 0 is a solid window")
        do { // Between solid and glass the colour of the veil stays, only its strength changes
            func tones() -> Set<Double> { Set(m.frosts.compactMap { f in f.subviews.compactMap { $0 as? Veil }.first }.filter { $0.window != nil }.map { v in v.updateLayer(); return ((v.layer!.backgroundColor!.components![0]) * 1000).rounded() }) }
            var seen: Set<Double> = []; for g in [0, 0.3, 0.6, 0.9] { l.setGlass(g); seen.formUnion(tones()) }; check(seen.count == 1, "one colour at every transparency: \(seen)")
        }
        l.setGlass(1); check(m.frosts.allSatisfy { $0.veiled == 0 }, "and 100 the bare glass"); l.setGlass(0.61); check(l.settings.glass == 0.6, "the slider catches on the usual value")
        m.state.setTileSize(1.5); m.state.setGap(12); check(l.input.size == 1.5 && l.margin == 20 && l.input.gap == 12, "sliders change the tiles")
        m.state.setTileSize(1); m.state.setGap(6)
        w.window.close()
        // Help
        let book = HelpWindow.shared.book
        HelpWindow.shared.show("README"); let h = HelpWindow.shared.window!; h.alphaValue = 0; h.orderBack(nil)
        check(book.pages.map(\.id) == ["README", "start", "import", "browse", "viewer", "edit", "albums", "files", "shortcuts", "problems"], "the pages of the help: \(book.pages.map(\.id))")
        check(book.pages.allSatisfy { !$0.title.isEmpty && $0.blocks.count > 3 && !$0.plain.contains("Ctrl") }, "with titles, text and the keys of the Mac")
        book.search = "smart star"; check(book.found.map(\.id) == ["albums"] || book.found.contains { $0.id == "albums" } && book.found.count < 4, "search in it: \(book.found.map(\.id))"); book.search = ""
        for lang in Words.languages { let p = HelpPage.all(lang.code); check(p.count == 10 && !p.contains { $0.plain.contains("Ctrl") || $0.plain.contains("Strg") }, "help in \(lang.code)") }
        check(NSApp.helpMenu?.items.count == 2, "it is in the menu")
        h.alphaValue = 1; await shot("help", 0.8, h); book.page = "albums"; await shot("help-albums", 0.6, h); book.page = "import"; await shot("help-import", 0.6, h); h.alphaValue = 0; h.close()
        l.setTheme("dark"); await picture("dark"); l.setTheme("light"); await picture("light"); l.setTheme("system")
        l.setGroup(.year); l.setMode(.film); await picture("film-year")
        click(g, CGPoint(x: g.bounds.midX, y: 300)); await until("the film strip opens") { v.active && !v.moving }
        key("\u{1b}", 53); await until("and closes") { !v.active }
        await outside()
        await copies()
        await editing()
        await filming()
        await drawings()
        await colours()
    }

    /// With BAMBOO_SHOTS=1: the pictures for the README and the web, of the demo library. The window is in front meanwhile,
    /// about half a minute, because only then the glass shows what is behind it. Each scene is saved with its shape beside it.
    private func shots() async {
        guard CGPreflightScreenCaptureAccess() else { check(false, "the screen may be recorded"); return }
        let v = m.viewer, screen = NSScreen.screens[0].visibleFrame
        let size = CGSize(width: min(1360, screen.width - 60), height: min(850, screen.height - 40))
        m.window.setFrame(CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: true)
        let behind = NSWindow(contentRect: m.window.frame.insetBy(dx: -24, dy: -16), styleMask: .borderless, backing: .buffered, defer: false)
        behind.isReleasedWhenClosed = false
        func find(_ name: String) -> Int { (0..<l.count).first { l.picture($0)!.name == name + ".jpg" } ?? 0 }
        func ids(_ names: [String]) -> Set<Int> { Set(names.map { l.picture(find($0))!.id }) }
        let scene = NSImageView(); scene.image = NSImage(contentsOfFile: l.picture(find("Lake in the fog"))!.path); scene.imageScaling = .scaleAxesIndependently; behind.contentView = scene
        TileCanvas.still = true; m.gallery.takeKeys()
        l.setTheme("dark"); l.scope = "all"
        for (name, all) in [("Best of 2026", ["Red panda", "Golden Gate", "Sunset on the peak", "Bridge at sunset", "Lonely tree", "Deer"]), ("Trips", ["Sea stacks", "Town in the bay"]), ("Snow", ["Sun over the peaks", "Red cabin", "White plain", "Arctic foxes"]), ("Wallpapers", ["Lake in the morning", "Midday dunes", "Under the stars"])] {
            let id = l.createAlbum(name, parent: 0); l.addToAlbum(id, ids: ids(all))
            if name == "Trips" { let a = l.createAlbum("By the sea", parent: id); l.addToAlbum(a, ids: ids(["Sea stacks", "Beach umbrellas", "Evening shore"])); let b = l.createAlbum("Mountains", parent: id); l.addToAlbum(b, ids: ids(["Dawn in the clouds", "Meadows at noon"])) }
        }
        l.createSmartAlbum("Portraits", { var r = Rule(); r.filter.shape = "portrait"; return r }())
        for n in ["Red panda", "Golden Gate", "Lonely tree", "Town in the bay"] { l.star(find(n)) }
        m.window.alphaValue = 1; behind.level = .floating; m.window.level = .floating; behind.orderFrontRegardless(); m.window.orderFrontRegardless()
        NSApp.activate(); m.window.makeKeyAndOrderFront(nil)       // the buttons of the window have their colours only then
        l.unfoldFolder(l.roots[0] + "/Animals")
        func take(_ name: String, _ after: Double = 0.9) async { await wait(after); await front(name); await shot(name + "-shape", 0) }
        /// Nothing of it is written.
        func editor() async {
            l.scope = "all"; v.open(find("Sunset on the peak")); await wait(1); v.edit(); await until("the editor") { v.editor?.ready == true }; guard let e = v.editor else { return }
            for k in ["editorCurve", "editorShades", "editorDetail"] { UserDefaults.standard.removeObject(forKey: k) }
            e.change { $0.look.exposure = 0.35; $0.look.shadows = 30; $0.look.contrast = 12; $0.look.warmth = 18; $0.look.saturation = 10 }; await take("editor", 1.2)
            e.mode = .crop; e.setRatio(1.5); e.straighten(-2.5); await take("editor-crop", 1.2)
            e.mode = .light; e.revert(); v.close(); await wait(0.6)
        }
        if ProcessInfo.processInfo.environment["BAMBOO_SHOTS"] == "editor" { await wait(1.5); await editor(); behind.close(); m.window.alphaValue = 0; return }
        await wait(2)
        // The same picture in every colour, for the web
        if ProcessInfo.processInfo.environment["BAMBOO_SHOTS"] == "colours" {
            l.setGroup(.month); await wait(1)
            for (n, h) in HighlightColour.allCases.filter({ $0 != .accent && $0 != .folder }).enumerated() { l.setHighlight(h.rawValue); await take("months-\(n + 1)") }
            l.setHighlight("accent"); behind.close(); m.window.alphaValue = 0; return
        }
        l.setGroup(.month); await take("months")
        l.setGap(0); l.setGroup(.none); await take("no-gaps"); l.setGap(6)
        l.setMode(.squares); await take("squares"); l.setMode(.list); await take("list")
        l.setMode(.film); m.gallery.show(find("Deer")); await take("film", 1.5); l.setMode(.tiles)
        l.scope = "albums"; await take("albums")
        l.scope = "all"; v.open(find("Red panda")); await take("viewer-portrait", 1.5); v.close(); await wait(0.6)
        v.open(find("Sunset on the peak")); await wait(1.2); v.toggleDetails(); v.toggleFilm(); await take("viewer", 1.5); v.toggleDetails(); v.toggleFilm(); v.close(); await wait(0.6)
        await editor()
        l.addFolder(URL(fileURLWithPath: "/Volumes/Phone")); await until("the phone is read") { !l.scanning && l.folderRows.count > 8 }; l.findCopies(); await until("the copies are found") { !l.copySearch && l.count > 0 }; await take("duplicates")
        l.removeFolder("/Volumes/Phone"); l.scope = "all"; l.setTheme("light"); l.setGroup(.month); await take("light"); l.setTheme("dark")
        l.filter.shape = "landscape"; l.filter.from = "2026-08"; m.state.filtering = true; await take("filters", 1.2); m.state.filtering = false
        // The video, the import and a colour of one's own
        if let film = (0..<l.count).first(where: { l.picture($0)!.video }) ?? { l.filter = Filter(); return (0..<l.count).first { l.picture($0)!.video } }() {
            v.open(film); await wait(1.2); key(" "); await until("the video plays") { v.video.playing && v.video.time > 4 }; key(" "); await wait(0.3); await take("video", 0.6); v.close(); await wait(0.6)
        } else { check(false, "a video in the demo library") }
        l.filter = Filter(); l.setGroup(.none)
        if FileManager.default.fileExists(atPath: "/Volumes/EOS_DIGITAL/DCIM") {
            let d = UserDefaults.standard, keys = ["importFolder", "importFolders", "importNames", "importPattern", "importSecond"], old = keys.map { d.string(forKey: $0) }
            defer { for (k, o) in zip(keys, old) { d.set(o, forKey: k) } }
            for k in keys { d.removeObject(forKey: k) }; d.set("/Volumes/Photos", forKey: "importFolder")
            l.openCard("/Volumes/EOS_DIGITAL", name: "EOS_DIGITAL"); await until("the card is read") { l.card?.looking == false }; await take("import", 2)
            m.importChosen(); await until("the sheet") { m.window.attachedSheet != nil }; await take("import-sheet", 1)
            if let s = m.window.attachedSheet { m.window.endSheet(s) }; await wait(0.6); l.closeCard("/Volumes/EOS_DIGITAL")
        } else { check(false, "the demo card") }
        l.scope = "all"; l.setHighlight("purple"); await wait(0.6); l.toggle(1, range: false); l.toggle(3, range: false); l.toggle(4, range: false); await take("colour", 1); l.clearSelection(); l.setHighlight("accent")
        behind.close(); m.window.alphaValue = 0
    }

    /// With --language: only pictures, to see that the texts fit.
    private func language() async {
        let w = m.settings, book = HelpWindow.shared.book
        l.setGroup(.month); l.setGap(0); l.toggle(1, range: false); await picture("selected"); l.clearSelection()
        m.state.openSettings(); w.window.orderBack(nil); await shot("settings-view", 0.6, w.window); w.select(1); await shot("settings-folders", 0.8, w.window); m.thumbs.pretend(12_345, 21_189); w.select(2); await wait(1.5); await shot("settings-storage", 0.8, w.window); m.thumbs.stopPreparing(); w.window.close()
        l.filter.shape = "landscape"; m.window.alphaValue = 1; m.state.filtering = true; await wait(0.8)
        if let pop = NSApp.windows.first(where: { $0 !== m.window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) { await shot("filters", 0.3, pop) }
        m.state.filtering = false; await wait(0.4); m.window.alphaValue = 0; l.filter = Filter()
        m.viewer.open(5); await wait(0.8); m.viewer.toggleDetails(); await picture("details"); m.viewer.edit(); await wait(1); await picture("edit-light"); m.viewer.editor?.mode = .crop; await wait(0.5); await picture("edit-crop"); m.viewer.editor?.mode = .cover; await wait(0.5); await picture("edit-cover"); m.viewer.close(); await wait(0.5)
        l.toggle(1, range: false)
        for k in [Making.Kind.resize, .convert, .export] { m.make(k, nil); await wait(0.8); if let s = m.window.attachedSheet { if let c = s.contentView, let r = c.bitmapImageRepForCachingDisplay(in: c.bounds) { c.cacheDisplay(in: c.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("edit-\(k.rawValue).png")) }; m.window.endSheet(s) }; await wait(0.5) }
        l.clearSelection()
        HelpWindow.shared.show("shortcuts"); let h = HelpWindow.shared.window!; h.orderBack(nil); await shot("help", 0.8, h); book.page = "import"; await shot("help-import", 0.6, h); h.close()
        check(book.pages.count == 10 && l.count > 0, "in \(Words.shared.language)")
        log += (NSApp.mainMenu?.items ?? []).map { "\($0.submenu?.title ?? ""): " + ($0.submenu?.items ?? []).map(\.title).joined(separator: ", ") }.joined(separator: "\n") + "\n"
    }

    /// The overview, an album with albums, Starred, dropping, own order, smart albums.
    private func albums(_ a: Int) async {
        let g = m.gallery, c = g.canvas!
        for (n, name) in ["Holidays", "House", "Autumn"].enumerated() { let id = l.createAlbum(name, parent: 0); l.addToAlbum(id, ids: Set((n * 4..<n * 4 + 5).compactMap { l.picture($0)?.id })) }
        l.filter.shape = "portrait"; m.state.saveSearch(l); check(m.state.naming?.rule?.filter.shape == "portrait", "a search asks for a name"); await picture("naming-smart")
        m.state.naming?.text = "Portraits"; m.state.endNaming(true, l)
        let smart = l.scopeAlbum; check(l.album(smart)?.rule != nil && l.limits.active == 0 && l.count > 0, "and becomes an album: \(l.count)"); await picture("smart")
        check(!m.menu(for: 0).items.map(\.title).contains("Remove from This Album") && m.menu(for: 0).items.map(\.title).contains("Use as Album Cover"), "nothing is taken out of it by hand")
        l.scope = "albums"; await until("covers are drawn") { c.cardsDrawn >= 5 }; await picture("albums")
        check(l.cards.count == 5 && l.count == 0, "the overview has the top albums: \(l.cards.map(\.name))")
        func middle(_ n: String) -> CGPoint { let r = l.cardLayout.rects[l.cards.firstIndex { $0.name == n }!]; return CGPoint(x: r.midX, y: r.midY) }
        check(c.card(at: middle("House"))?.name == "House" && m.menu(for: c.card(at: middle("House"))!).items.count >= 6, "a tile has a menu")
        g.takeKeys(); key(right, 124); check(g.card == 0, "arrows go to the albums"); key(right, 124); key(down, 125); await picture("albums-cursor"); let at = l.cards[g.card!].key; key("\r", 36); check(l.scope == at, "Return opens the album")
        l.scope = "albums"; l.setMode(.film); check(!g.pane.isHidden && g.strip.isHidden, "also in the film strip"); l.setMode(.tiles)
        // Pictures dropped on an album
        let ids = Set([l.albumTree.first { $0.name == "House" }!.album].flatMap { id -> [Int] in l.scope = "album:\(id)"; return (0..<2).map { l.picture($0)!.id } }); l.scope = "albums"
        let had = l.cards.first { $0.name == "Mountains" }!.count
        check(c.drop(ids, at: middle("Portraits")) == .none && !c.take(ids, at: middle("Portraits")), "a smart album takes nothing"); check(c.take(ids, at: middle("Mountains")), "a tile takes pictures")
        check(l.cards.first { $0.name == "Mountains" }!.count == had + 2, "and they are in the album")
        click(c, middle("Mountains")); check(l.scope == "album:\(a)" && l.cards.map(\.name) == ["Tatras"], "a click opens it, with the album inside"); await wait(0.5); await picture("album-inside")
        g.takeKeys(); key(right, 124); key(down, 125); check(g.card == nil && g.current == 0, "below the albums the pictures begin"); key(String(UnicodeScalar(NSUpArrowFunctionKey)!), 126); check(g.card == 0, "and back up")
        // Own order
        let last = l.picture(l.count - 1)!.id, first = l.layout.rects[0]
        check(c.drop([last], at: CGPoint(x: first.minX + 5, y: first.midY)) == .place(0, after: false), "a place between pictures"); c.take([last], at: CGPoint(x: first.minX + 5, y: first.midY))
        check(l.picture(0)!.id == last && l.inOwnOrder, "a picture is moved to the front"); l.setSort(.taken)
        // Stars
        l.starPlace("album:\(a)"); l.starPlace("folder:" + l.roots[0]); l.scope = "starred"; await wait(0.8); await picture("starred")
        check(l.cards.map(\.kind) == [.album, .folder] && l.count == l.starredCount && l.layout.rects.first.map { $0.minY > l.cardLayout.bottom } ?? true, "stars of albums and folders are above the pictures")
        if CGPreflightScreenCaptureAccess() { m.window.alphaValue = 1; l.scope = "albums"; for t in ["dark", "light"] { l.setTheme(t); await shot("real-albums-\(t)", 1) }; l.setTheme("system"); m.window.alphaValue = 0 }
        l.starPlace("album:\(a)"); l.starPlace("folder:" + l.roots[0]); l.scope = "all"
    }

    /// The Trash, copies, dragging and pictures from other folders. Works on copies in a folder of its own.
    private func outside() async {
        let g = m.gallery, v = m.viewer, c = g.canvas!, fm = FileManager.default
        l.setMode(.tiles); l.setGroup(.none); l.scope = "all"; l.clearSelection()
        let own = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/share/ailurus/bamboo-pictures-mac/test/own"), away = own.deletingLastPathComponent().appendingPathComponent("away")
        for f in [own, away] { try? fm.removeItem(at: f); try? fm.createDirectory(at: f, withIntermediateDirectories: true) }
        let some = (0..<l.count).compactMap { l.picture($0) }.filter { $0.kind == "jpg" && $0.readable }.prefix(5)
        for (n, p) in some.enumerated() { try? fm.copyItem(at: p.url, to: own.appendingPathComponent("own\(n).jpg")); try? fm.copyItem(at: p.url, to: away.appendingPathComponent("away\(n).jpg")) }
        let before = l.total
        l.addFolder(own); await until("a folder of our own") { !l.scanning && l.total == before + 5 }
        l.scope = "folder:" + own.path; check(l.count == 5, "with five pictures"); await wait(0.3)
        g.takeKeys(); key("\u{7f}", 51); await wait(0.3); check(l.count == 5 && g.pointed == .nothing, "Delete does nothing when no picture is pointed at")
        l.star(1); let kept = l.picture(1)!.id
        l.toggle(1, range: false); l.toggle(2, range: false); await picture("selected-trash")
        let item = NSApp.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }.first { $0.title == "Move to Trash" }!
        check(m.validateMenuItem(item) && item.keyEquivalent == "\u{8}", "⌘⌫ is in the menu"); m.moveToTrash(nil)
        await until("the selection goes to the Trash") { l.count == 3 }; check(l.selection.isEmpty && l.canUndo && m.state.noteUndo, "and can be undone"); await picture("trashed")
        check(try! fm.contentsOfDirectory(atPath: own.path).count == 3, "the files are gone from the folder")
        c.undo(nil); await until("Undo brings them back") { l.count == 5 }; check(l.index(of: kept).flatMap { l.picture($0) }?.starred == true, "with the star"); await wait(0.2)
        check(try! fm.contentsOfDirectory(atPath: own.path).count == 5, "the files are back too")
        g.takeKeys(); l.toggle(1, range: false); key("\u{7f}", 51); await until("Delete takes the selected tile") { l.count == 4 }
        c.undo(nil); await until("Undo brings it back too") { l.count == 5 }; await wait(0.2)
        l.star(l.index(of: kept))
        do { // a folder gets a new name in the panel, only with Enter, and its small pictures move along
            let path = l.folderRows[0].path, name = (path as NSString).lastPathComponent, up = (path as NSString).deletingLastPathComponent, total = l.total
            func rename() { PlaceMenu.items("folder:" + l.folderRows[0].path, l, m.state).compactMap { $0 }.first { $0.title == "Rename…" }?.run() }
            rename(); await wait(0.4); check(m.state.naming?.folder == path && m.state.naming?.text == name && m.window.firstResponder is NSTextView, "the name is in a field"); await picture("rename-folder")
            m.state.naming?.text = "Not This"; m.window.makeFirstResponder(c); await wait(0.4); check(m.state.naming == nil && l.folderRows[0].path == path, "leaving the field changes nothing")
            rename(); await wait(0.3); m.state.naming?.text = "Other Name"; key("\r", 36); await until("it is renamed") { l.folderRows.first?.path == up + "/Other Name" && !l.scanning }
            do { // a small picture is found under the new path without the file
                let p = l.picture(0)!; var q = p, got = false, asked = false; q.path = "/nowhere/" + p.name
                _ = m.thumbs.load(p, 320) { asked = $0 != nil }; await until("a small picture") { asked }
                m.thumbs.follow([.init(was: p, path: q.path)]); _ = m.thumbs.load(q, 320) { got = $0 != nil }; await until("it moves along") { got }
                m.thumbs.follow([.init(was: q, path: p.path)])
            }
            check(l.total == total && m.state.note.contains("Other Name"), "and it is said: \(m.state.note)")
            l.renameFolder(up + "/Other Name", name); await until("and back") { l.folderRows.first?.path == path && !l.scanning }; check(l.total == total, "with all pictures"); m.window.makeFirstResponder(c); await wait(0.3)
        }
        do { // the menu stays with its picture when the order changes under it
            let menu = m.menu(for: 1), id = l.picture(1)!.id, item = menu.items.first { $0.title == "Add or Remove Star" }!, was = l.settings.ascending, stars = l.starredCount
            l.setAscending(!was); check(l.index(of: id) != 1, "the order changed")
            menu.performActionForItem(at: menu.index(of: item)); check(l.starredCount == stars + 1 && l.index(of: id).flatMap { l.picture($0) }?.starred == true, "the star went to another picture")
            l.star(l.index(of: id)); l.setAscending(was); await wait(0.3)
        }
        v.open(1); await until("open") { !v.moving && v.sharp }
        let first = v.model.picture!.id, next = l.picture(2)!.id
        for t in [v as NSResponder, c] {     // a held key takes nothing
            t.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: m.window.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: true, keyCode: 51)!)
        }
        await wait(0.3); check(l.count == 5, "a held Delete takes no picture: \(l.count)")
        key("\u{7f}", 51); await until("Delete in the viewer") { l.count == 4 }; await wait(0.3); check(v.active && v.model.picture?.id == next && v.sharp, "the next picture takes its place"); await picture("viewer-trashed")
        v.undo(nil); await until("and back") { l.count == 5 }; check(v.model.picture?.id == first, "Undo shows it again")

        // Copying, on a pasteboard of our own
        let board = NSPasteboard(name: .init("cz.red-panda.bamboo-pictures.test"))
        m.copy(v.index, to: board); check((board.readObjects(forClasses: [NSURL.self]) as? [URL])?.map(\.path) == [v.model.picture!.path], "the file is copied")
        await until("and the picture") { board.types?.contains(.png) == true }
        let image = board.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }; check(image?.pixelsWide == v.model.picture!.width, "in its full size: \(image?.pixelsWide ?? 0)"); check(board.string(forType: .fileURL) != nil, "beside the file")
        // Dragging out
        var out: [URL] = []; PictureDrag.shared.asked = { out = $0 }
        l.setPictureSize("fit"); key("0"); await wait(0.2)
        func pull(_ view: NSView, _ p: CGPoint) { let q = view.convert(p, to: nil); mouse(.leftMouseDown, q); for n in 1...4 { mouse(.leftMouseDragged, CGPoint(x: q.x + 5 * Double(n), y: q.y)) }; mouse(.leftMouseUp, CGPoint(x: q.x + 20, y: q.y)) }
        pull(v, CGPoint(x: 640, y: 400)); check(out.map(\.path) == [v.model.picture!.path] && !v.bare, "the open picture is dragged out: \(out)")
        key("\u{1b}", 53); await until("closed") { !v.active }; await wait(0.3)
        out = []; pull(c, middle(0)); check(out.count == 1 && !v.active, "a tile is dragged out"); l.selectAll(); out = []; pull(c, middle(0)); check(out.count == 5 && l.selection.count == 5, "with all that are selected"); l.clearSelection()
        PictureDrag.shared.asked = nil
        l.removeFolder(own.path)

        // A picture from outside the library
        let total = l.total, roots = l.roots
        l.search = "nothing"; l.open(away.appendingPathComponent("away3.jpg"))
        check(v.active && v.model.picture?.name == "away3.jpg" && l.search.isEmpty, "a picture from another folder opens at once"); await until("the others of its folder come") { l.count == 5 && v.sharp }
        check(l.total == total && l.roots == roots && l.scope == "opened" && v.model.picture?.name == "away3.jpg", "the library stays as it was"); await picture("opened")
        check(!m.menu(for: v.index!).items.map(\.title).contains("Add or Remove Star"), "without a star and albums"); key("s"); check(l.starredCount == 1, "S does nothing: \(l.starredCount)")
        key("\u{1b}", 53); await until("closed") { !v.active }; await wait(0.3); await picture("opened-tiles")
        let inside = l.roots[0]; l.scope = "all"; let known = l.picture(3)!; l.open(known.url); check(v.active && v.model.picture?.id == known.id && l.scope == "folder:" + known.folder && isUnder(l.scope.dropFirst(7) + "/x", inside), "a picture of the library opens in its folder: \(l.scope)")
        key("\u{1b}", 53); await until("closed") { !v.active }
        l.open(URL(fileURLWithPath: "/etc/hosts")); check(!v.active && !m.state.note.isEmpty, "what is no picture is refused: \(m.state.note)")
        // A disk without a Trash asks first. BAMBOO_NO_TRASH=<folder there with one picture>
        if let far = ProcessInfo.processInfo.environment["BAMBOO_NO_TRASH"] {
            l.addFolder(URL(fileURLWithPath: far)); l.scope = "folder:" + far; await until("the far folder") { l.count == 1 && !l.scanning }
            l.trash(0); await until("it asks") { m.window.attachedSheet != nil }; check(l.count == 1, "nothing is deleted yet"); if let s = m.window.attachedSheet { m.window.endSheet(s, returnCode: .alertFirstButtonReturn) }
            await wait(0.5); check(l.count == 1 && fm.fileExists(atPath: l.picture(0)!.path), "Cancel keeps it"); let path = l.picture(0)!.path
            l.trash(0); await until("it asks again") { m.window.attachedSheet != nil }; if let s = m.window.attachedSheet { m.window.endSheet(s, returnCode: .alertSecondButtonReturn) }
            await until("a yes deletes it") { l.count == 0 }; check(!fm.fileExists(atPath: path), "for good"); l.removeFolder(far)
        }
        for f in [own, away] { try? fm.removeItem(at: f) }
    }
    /// The same files in two folders of our own, unlike any other picture of the test.
    private func copies() async {
        let g = m.gallery, fm = FileManager.default, own = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/share/ailurus/bamboo-pictures-mac/test/twice")
        l.setMode(.tiles); l.setGroup(.none); l.scope = "all"; l.clearSelection()
        try? fm.removeItem(at: own)
        for f in ["Trip", "Phone"] { try? fm.createDirectory(at: own.appendingPathComponent(f), withIntermediateDirectories: true) }
        let some = (0..<l.count).compactMap { l.picture($0) }.filter { $0.kind == "jpg" && $0.readable }.prefix(4)
        for (n, p) in some.enumerated() {
            guard var d = try? Data(contentsOf: p.url) else { continue }
            d.append(Data("twice \(n)".utf8))
            for path in ["Trip/IMG_\(n).jpg", "Phone/IMG_\(n) (1).jpg"] { try? d.write(to: own.appendingPathComponent(path)) }
        }
        let before = l.total; l.addFolder(own); await until("two folders with the same") { !l.scanning && l.total == before + 8 }
        let trip = "folder:" + own.path + "/Trip", phone = "folder:" + own.path + "/Phone"
        l.scope = phone; await wait(0.3); check(g.canvas.line.superview == nil && m.copyBar.isHidden, "nothing is told before a search")
        let find = PlaceMenu.items(phone, l, m.state).compactMap { $0 }.first { $0.title == "Find Duplicates" }; check(find != nil, "in the menu of a folder"); find?.run()
        await until("copies are found") { !l.copySearch && l.count == 8 }; await wait(0.4)
        check(l.shownSpare == 4 && !m.copyBar.isHidden && l.picture(0)!.name == "IMG_\(l.picture(0)!.name.dropFirst(4).prefix(1)).jpg", "four can go: \(l.shownSpare)"); await picture("copies")
        check(l.mode == .list && l.layout.rects[1].width == l.layout.rects[0].width && l.layout.rects[1].minY > l.layout.rects[0].maxY, "a row for each copy")
        check(g.canvas.pillOnPicture(0) && g.canvas.pillOnPicture(1), "Stays is on each picture")
        for i in 0..<2 { let t = g.canvas.told(i) ?? ("", 0, 1); check(t.path == l.picture(i)!.path && t.need <= t.room, "the whole path is there: \(t)") }
        let wide = m.window.frame; m.window.setFrame(CGRect(x: wide.minX, y: wide.minY, width: 720, height: wide.height), display: true); await wait(0.5)
        do { let t = g.canvas.told(1) ?? ("", 0, 1); check(t.path == l.picture(1)!.path && t.need <= t.room, "also in a small window: \(t) \(g.canvas.bounds.width)") }; await picture("copies-small"); m.window.setFrame(wide, display: true); await wait(0.4)
        func bare(_ x: NSMenu) -> [String] { x.items.flatMap { i in (i.isSeparatorItem || i.image != nil ? [] : [i.title]) + (i.submenu.map(bare) ?? []) } }
        let menu = m.menu(for: 1); check(bare(menu).isEmpty && menu.items.map(\.title).contains("Keep This One"), "the menu of a copy")
        menu.performActionForItem(at: menu.items.firstIndex { $0.title == "Keep This One" }!); await wait(0.3); check(l.picture(1)!.name.contains("(1)") && l.copyState(l.picture(1)!) == .stays && l.copyState(l.picture(0)!) == .goes, "another one can stay")
        let boxes = l.layout.rects.prefix(2).map { CGPoint(x: $0.minX + 25, y: $0.minY + 20) }; click(g.canvas, boxes[0]); await wait(0.3); check(l.copyState(l.picture(0)!) == .stays && l.copyState(l.picture(1)!) == .stays && l.shownSpare == 3 && !m.viewer.active, "a click on Stays ticks it"); await picture("copies-ticks")
        click(g.canvas, boxes[0]); click(g.canvas, boxes[1]); await wait(0.3); check(l.copyState(l.picture(1)!) == .stays && l.shownSpare == 4 && m.state.note == "One of the copies has to stay", "the last one stays: \(m.state.note)")
        l.keepAllCopies(0); await wait(0.3); check(l.shownSpare == 3 && l.copyState(l.picture(0)!) == .stays && l.copyState(l.picture(1)!) == .stays, "or both of them")
        l.scope = "all"; l.setMode(.film); l.scope = "duplicates"; await wait(0.4); check(l.mode == .list && !l.film, "also after the film strip"); l.scope = "all"; check(l.mode == .film, "which returns"); l.setMode(.tiles)
        l.scope = phone; await wait(0.4); check(l.folderCopies == 3 && g.canvas.line.superview != nil && g.canvas.line.frame.maxY < l.layout.rects[0].minY, "the folder tells of them"); await picture("copies-line")
        let top = l.layout.rects[0].minY; l.setGroup(.folder); await wait(0.4); let row = l.layout.headings[0].pos + 10
        check(g.canvas.line.superview != nil && abs(g.canvas.line.frame.midY - row) < 1 && g.canvas.line.frame.maxX <= g.canvas.bounds.width && g.canvas.line.frame.width < 600, "it is on the line of the title: \(g.canvas.line.frame)"); await picture("copies-title")
        l.setGroup(.none); await wait(0.3); check(l.layout.rects[0].minY == top && g.canvas.line.frame.height == 38, "and alone again")
        let at = g.canvas.line.convert(CGPoint(x: g.canvas.line.bounds.width - 40, y: 19), to: nil), hit = m.window.contentView!.superview!.hitTest(at)
        check(hit.map { $0.isDescendant(of: g.canvas.line) } == true, "its buttons are reached")
        l.findCopies(String(phone.dropFirst(7))); await until("and shows them") { l.count == 8 && !l.copySearch }
        m.state.trashCopies(); await until("it asks") { m.window.attachedSheet != nil }; await front("copies-ask")
        if let s = m.window.attachedSheet { m.window.endSheet(s, returnCode: .alertFirstButtonReturn) }
        await until("they go") { l.shownSpare == 0 && !l.comparing && m.state.noteUndo }; await picture("copies-gone")
        check((try? fm.contentsOfDirectory(atPath: own.path + "/Trip").count) == 4 && (try? fm.contentsOfDirectory(atPath: own.path + "/Phone").count) == 1, "one of each stays")
        m.undoTrash(); await until("and come back") { l.shownSpare == 3 && !l.copySearch }
        l.scope = phone; l.hideCopies(); await wait(0.3); check(l.folderCopies == 0 && g.canvas.line.superview == nil, "the line can be hidden"); l.scope = trip; await wait(0.3); check(l.folderCopies == 3 && g.canvas.line.superview != nil, "other folders still tell")
        l.scope = "folder:" + own.path; await wait(0.3); check(l.folderCopies == 3 && l.folderCopiesDeep, "and say that they count below"); await picture("copies-deep"); l.setSubfolders(false); await wait(0.3); check(l.folderCopies == 0, "or not"); l.setSubfolders(true)
        l.scope = "duplicates"; l.stopCopies(); l.selectAll(); await wait(0.3); check(m.copyBar.isHidden, "a selection has its own bar"); l.clearSelection()
        l.scope = "all"; l.removeFolder(own.path); await wait(0.3); try? fm.removeItem(at: own)
    }

    /// The editor, turning, sizes and formats, with copies of the sample pictures.
    /// A card in a reader, only read. BAMBOO_CARD=<its folder in /Volumes>, BAMBOO_EJECT=1 ejects it at the end,
    /// BAMBOO_PULL=1 waits for somebody to pull it out during the import. The copies are left for a check from outside.
    private func realCard() async {
        let path = ProcessInfo.processInfo.environment["BAMBOO_CARD"] ?? "", eject = ProcessInfo.processInfo.environment["BAMBOO_EJECT"] != nil, pull = ProcessInfo.processInfo.environment["BAMBOO_PULL"] != nil
        let fm = FileManager.default, to = out.appendingPathComponent("Imported"); try! fm.createDirectory(at: to, withIntermediateDirectories: true)
        m.followDevices(); await until("the card is under Devices") { l.devices.contains { $0.path == path } }
        guard let c = l.devices.first(where: { $0.path == path }) else { return }
        var from = Date(); l.openCard(c.path, name: c.name); await until("it is read", 60) { l.card?.looking != true }
        guard let card = l.card else { check(false, "the card went away while it was read"); return }
        print("read in \(Date().timeIntervalSince(from)) s: \(card.files.count) files, \(card.fresh) new, others \(card.others), skipped \(card.skipped)")
        await wait(4); await picture("card"); await shotIfAllowed("card-window")
        func ejectIt() async { let from = Date(); defer { print("eject: \(Date().timeIntervalSince(from)) s, \(m.state.note)") }; m.state.eject(c.path); await until("it is ejected", 30) { !fm.fileExists(atPath: c.path) && !l.devices.contains(c) }; check(l.card == nil, "nothing of it is left"); await until("and told") { m.state.note.contains("can be safely removed") } }
        if card.fresh == 0 { check(card.known.count == card.files.count && l.selection.isEmpty, "all of it is known from before: \(card.known.count)"); if eject { await ejectIt() }; return }
        let total = l.total, files = card.files; var got: Library.Report?; let show = l.onImported; l.onImported = { got = $0; show?($0) }
        from = Date(); l.startImport(Import(source: c.path, folder: to.path), files); await until("the import ends", 600) { got != nil && l.importing == nil }
        guard let r = got else { return }
        let o = r.outcome, t = ReportText(r)
        print("import in \(Date().timeIntervalSince(from)) s: \(o.ended), done \(o.done.count), failed \(o.failed.map { "\($0.file.name) \($0.why)" }), left \(o.left), whole \(r.count(.whole)), opens \(r.count(.opens)), damaged \(r.count(.damaged)), unknown \(r.count(.unknown))\n\(t)")
        await until("the summary") { m.window.attachedSheet != nil }; await wait(0.5); await sheet("card-report"); if let s = m.window.attachedSheet { m.window.endSheet(s) }
        await until("the copies are in the library", 60) { l.total == total + o.done.count && !l.scanning }
        if pull { check(o.ended == .gone && o.failed.isEmpty && o.done.count + o.left == files.count && t.trouble, "pulled out"); return }
        check(o.ended == .finished && o.failed.isEmpty && o.done.count == files.count, "all are copied"); check(l.card?.fresh == 0, "and known: \(l.card?.fresh ?? -1)")
        if eject { await ejectIt() }
    }
    private func film(_ url: URL, seconds: Int, _ w: Int, _ h: Int) {
        try? FileManager.default.removeItem(at: url)
        let out = try! AVAssetWriter(outputURL: url, fileType: .mov), i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        out.add(i); out.startWriting(); out.startSession(atSourceTime: .zero)
        for n in 0..<seconds * 25 {
            while !i.isReadyForMoreMediaData { usleep(1000) }
            var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, a.pixelBufferPool!, &b); CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
            c.setFillColor(CGColor(red: 0.1, green: 0.35, blue: 0.3, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.setFillColor(CGColor(red: 0.95, green: 0.7, blue: 0.2, alpha: 1)); c.fillEllipse(in: CGRect(x: Double(w - 200) * Double(n) / Double(seconds * 25), y: Double(h) / 2 - 100, width: 200, height: 200))
            CVPixelBufferUnlockBaseAddress(b!, []); a.append(b!, withPresentationTime: CMTime(value: Int64(n), timescale: 25))
        }
        i.markAsFinished(); let done = DispatchSemaphore(value: 0); out.finishWriting { done.signal() }; done.wait()
    }
    /// Drawings with the real service: only when they are asked for, sharp when they are large, and without other files.
    private func drawings() async {
        let fm = FileManager.default, dir = out.appendingPathComponent("Drawings"), v = m.viewer, c = m.gallery.canvas!, r = reader
        try? fm.removeItem(at: dir); try! fm.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? fm.removeItem(at: dir) }
        func svg(_ n: String, _ size: Int, _ inside: String) { try! Data("<svg xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink' width='\(size)' height='\(size)'>\(inside)</svg>".utf8).write(to: dir.appendingPathComponent(n)) }
        svg("a lines.svg", 24, "<circle cx='12' cy='12' r='9' fill='none' stroke='#000' stroke-width='2'/><path d='M8 12l3 3 5-6' fill='none' stroke='#0a7d4f' stroke-width='2'/>")
        let photo = l.picture(0)!.url      // blue sky and water
        svg("b steals.svg", 40, "<image width='40' height='40' href='\(photo.absoluteString)' xlink:href='\(photo.absoluteString)'/>")
        try! fm.copyItem(at: photo, to: dir.appendingPathComponent("c photo.\(photo.pathExtension)"))
        let before = l.total, was = l.settings; l.search = ""; l.filter = Filter(); l.addFolder(dir); await until("only the photo at first", 30) { l.total == before + 1 && !l.scanning }
        l.setDrawings(true); await until("drawings when asked for", 30) { l.total == before + 3 && !l.scanning }
        l.scope = "folder:" + dir.path; l.setMode(.tiles); l.setSort(.name); l.setAscending(true); l.setGroup(.none); await until("three of them") { l.count == 3 && l.picture(0)?.name == "a lines.svg" }
        guard l.count == 3 else { return }
        let steals = l.picture(1)!, a = l.picture(0)!, i = await Task.detached { r.image(steals.path, pixels: 100, large: false) }.value
        let bytes = i?.dataProvider?.data as Data?; check(bytes.map { d in (0..<100).allSatisfy { y in (0..<100).allSatisfy { x in let o = y * i!.bytesPerRow + x * 4; return Int(d[o]) <= Int(d[o + 2]) + 8 } } } ?? false, "a drawing gets no other file in the sandbox, only the red cross of the system")
        await picture("drawings"); await shotIfAllowed("drawings-window")
        click(c, middle(0)); await until("it opens") { v.active && !v.moving }; await wait(0.8); check(v.zoom == 1 && v.pictureFrame.height > 400, "as large as the window: \(v.pictureFrame)"); await shotIfAllowed("drawing-open")
        v.zoom(by: 4, at: CGPoint(x: v.area.midX, y: v.area.midY)); await until("drawn again for the size", 20) { m.thumbs.cached(a, 8192, large: true) != nil || m.thumbs.cached(a, 4096, large: true) != nil }; await wait(0.3); await shotIfAllowed("drawing-near")
        key("e"); await wait(0.2); check(v.editor == nil && m.state.note == "Vector images cannot be edited", "no editor: \(m.state.note)"); check(!m.menu(for: 0).items.map(\.title).contains("Edit"), "nor in the menu")
        key("\u{1b}", 53); await until("closed") { !v.active }
        l.setDrawings(false); await until("and gone again", 30) { l.total == before + 1 && !l.scanning }
        l.removeFolder(dir.path); await until("as before the drawings") { l.total == before && !l.scanning }; l.scope = "all"; l.setSort(Sorting(rawValue: was.sort) ?? .taken); l.setAscending(was.ascending); l.setGroup(Grouping(rawValue: was.group) ?? .none); l.setMode(TileLayout.Mode(rawValue: was.mode) ?? .tiles)
    }
    /// The colour of what is chosen: from the system at first, then every one of the settings, at once and everywhere.
    private func colours() async {
        let was = l.settings, c = m.gallery.canvas!
        check(l.settings.highlight == "accent" && Highlight.color == .controlAccentColor, "the colour of the system at first")
        l.scope = "all"; l.setMode(.tiles); await wait(0.4); l.toggle(0, range: false); l.toggle(2, range: false)
        for h in HighlightColour.allCases {
            l.setHighlight(h.rawValue); await wait(0.15)
            check(Highlight.color == h.color && !h.title.isEmpty, "\(h.rawValue)")
            check(c.markColour(0).map { $0 == h.color.cgColor } ?? false, "the marked tile in \(h.rawValue): \(String(describing: c.markColour(0)))")
        }
        for h in ["bamboo", "purple", "orange"] { l.setHighlight(h); await wait(0.4); await shotIfAllowed("colour-" + h) }
        // A folder that is chosen while the panel has the keys: its icon must be seen on the colour of the highlight.
        if CGPreflightScreenCaptureAccess(), let row = l.folderRows.first {
            func table(_ v: NSView) -> NSTableView? { v as? NSTableView ?? v.subviews.lazy.compactMap(table).first }
            l.scope = row.key; m.window.alphaValue = 1; NSApp.activate(); m.window.makeKeyAndOrderFront(nil); if let t = m.window.contentView.flatMap(table) { m.window.makeFirstResponder(t) }
            await wait(0.4); await shot("colour-folder", 0.3); m.window.alphaValue = 0
        }
        m.state.openSettings(); await wait(0.6); m.settings.window.alphaValue = 1; await shot("colour-settings", 0.6, m.settings.window); m.settings.window.alphaValue = 0; m.settings.window.close()
        l.setHighlight("nonsense"); await wait(0.15); check(Highlight.color == .controlAccentColor, "an unknown one is the colour of the system")
        l.clearSelection(); l.setHighlight(was.highlight); l.setMode(TileLayout.Mode(rawValue: was.mode) ?? .tiles)
    }
    /// Videos among the pictures: tiles, the pointer, the player and another app.
    private func filming() async {
        let fm = FileManager.default, dir = out.appendingPathComponent("Films"), g = m.gallery, v = m.viewer, c = g.canvas!, player = v.video
        try? fm.removeItem(at: dir); try! fm.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? fm.removeItem(at: dir) }
        film(dir.appendingPathComponent("a wide.mov"), seconds: 8, 1280, 720); film(dir.appendingPathComponent("b tall.mov"), seconds: 2, 720, 1280)
        try! Data(repeating: 7, count: 90_000).write(to: dir.appendingPathComponent("c broken.mp4")); try! fm.copyItem(at: l.picture(0)!.url, to: dir.appendingPathComponent("d still.\(l.picture(0)!.url.pathExtension)"))
        let before = l.total, was = l.settings; l.search = ""; l.filter = Filter(); l.setMode(.tiles); l.addFolder(dir); await until("videos are in the library", 30) { l.total == before + 4 && !l.scanning }
        l.scope = "folder:" + dir.path; l.setSort(.name); l.setAscending(true); l.setGroup(.none); await until("four of them") { l.count == 4 && l.picture(0)?.name == "a wide.mov" }
        guard l.count == 4 else { return }
        let wide = l.picture(0)!, tall = l.picture(1)!
        check(wide.width == 1280 && abs(wide.length - 8000) < 100 && tall.height == 1280 && !l.picture(2)!.readable, "read in the sandbox: \(wide.width) \(wide.length) \(tall.height)")
        await until("frames as small pictures") { m.thumbs.cached(wide, Thumbs.step(500)) != nil || c.drawn == 3 }; await picture("films"); check(l.amount(4) == "4 items", "not all are pictures")
        // Under the pointer
        func point(_ i: Int) { let e = NSEvent.mouseEvent(with: .mouseMoved, location: c.convert(middle(i), to: nil), modifierFlags: [], timestamp: 0, windowNumber: m.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!; c.mouseMoved(with: e) }
        TileCanvas.alone = true; TileCanvas.others = 0; defer { TileCanvas.alone = false; log += "the mouse of the computer came \(TileCanvas.others) times\n" }
        point(0); check(!c.hover.playing, "not at once"); await until("it plays under the pointer") { c.hover.playing && c.hover.shown != nil }; check(c.hover.muted && c.hover.id == wide.id, "without sound"); await shotIfAllowed("films-hover")
        check(c.hover.shown.map { abs($0.width - l.layout.rects[0].width) < 1 } ?? false, "on its tile only: \(String(describing: c.hover.shown)) \(l.layout.rects[0])")
        point(1); await until("the next one instead") { c.hover.playing && c.hover.id == tall.id }; await wait(2.6); check(c.hover.playing, "again and again"); point(3); check(!c.hover.playing && c.hover.id == 0 && c.hover.shown == nil, "a picture stops it")
        point(2); await wait(0.5); check(!c.hover.playing, "a broken one does nothing"); point(0); await until("again") { c.hover.playing }
        // Open
        click(c, middle(0)); await until("it opens") { v.active && !v.moving }; check(!c.hover.playing, "the one in the tile stopped"); await wait(0.4)
        check(!player.playing && !player.opened && v.model.plays && v.bars[1].alphaValue == 1, "it waits, with its controls in the bar"); await picture("film-open")
        key(" "); await until("Space plays") { player.playing && player.time > 0.3 }; check(!player.silent && player.layer.superlayer != nil && !player.layer.isHidden, "with sound"); check(v.index == 0, "and stays on it"); await shotIfAllowed("film-plays")
        key(" "); await until("and stops") { !player.playing }; let at = player.time; await wait(0.3); check(abs(player.time - at) < 0.15, "it stands")
        player.scrub(true); for t in [1.0, 3, 5, 6] { player.go(t) }; await until("it moves with the bar") { abs(player.real - 6) < 0.05 }; check(!player.playing && player.time == 6, "and does not run yet"); player.scrub(false); check(!player.playing, "it was not running")
        player.go(7.6); key(" "); await until("to the end") { !player.playing && player.time > 7.8 }; key(" "); await until("and from the start") { player.playing && player.time < 2 && player.time > 0.1 }
        player.muted = true; check(player.silent, "the sound goes off"); player.muted = false
        ViewerView.patience = 0.3; ViewerView.pointerAway = true; key(" "); key(" "); await until("the panel goes away while it plays") { v.quiet }; if !v.quiet { check(false, "it stayed: plays \(player.playing) at \(player.time), controls \(v.controls), details \(v.model.details)") }; ViewerView.pointerAway = false; check(v.bars[1].frame.width > 500 && v.bars.count == 3, "one bar \(v.bars[1].frame)")
        let e = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: 600, y: 400), modifierFlags: [], timestamp: 0, windowNumber: m.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!; ViewerView.patience = 60; v.mouseMoved(with: e); check(!v.quiet && v.controls, "and comes with the pointer")
        key("e"); check(v.editor == nil, "no editor"); await wait(0.2); check(m.state.note == "Videos cannot be edited" && m.noteFrame.maxY <= v.bars[1].frame.minY, "the note stands above the bar: \(m.noteFrame) \(v.bars[1].frame)"); let size = try? Data(contentsOf: wide.url).count; key("r"); await wait(0.3); check(l.work == nil && (try? Data(contentsOf: wide.url).count) == size, "not turned")
        check(!m.menu(for: 0).items.map(\.title).contains("Edit") && m.menu(for: 0).items.map(\.title).contains("Open in Another App"), "its menu: \(m.menu(for: 0).items.map(\.title))")
        key(right); check(!player.playing && !player.opened && player.picture?.id == tall.id, "the next one waits"); await wait(0.8); await picture("film-tall")
        key(right); await wait(0.6); check(!v.model.plays, "no controls for a broken one"); await picture("film-broken"); key(" "); check(!player.playing, "nor does it play")
        key(right); await wait(0.6); check(!v.model.plays && player.picture == nil, "nor for a picture"); check(ViewerDetails.rows(v.model.picture, Facts()).contains { $0.title == "Kind" && $0.text == l.picture(3)!.url.pathExtension.uppercased() }, "the kind of a picture is told: \(ViewerDetails.rows(v.model.picture, Facts()))"); key(left); key(left); key(" "); await until("plays") { player.playing }; key("\u{1b}", 53); check(!player.playing && !player.opened, "closing ends it"); await until("closed") { !v.active }
        // The bar stays one row in every width
        click(c, middle(0)); await until("open for the widths") { v.active && !v.moving }; let usual = m.window.frame.size
        await wait(0.5); await shotIfAllowed("bar-wide"); let tall0 = v.bars[1].frame.height; m.window.setContentSize(CGSize(width: 760, height: 520)); await wait(0.7); check(v.bars[1].frame.height == tall0 && v.bars[1].frame.minX >= 9 && v.bars[1].frame.maxX <= v.area.maxX - 9, "narrow: \(v.bars[1].frame) in \(v.area)"); await shotIfAllowed("bar-narrow")
        v.toggleDetails(); await wait(1.2); check(v.model.tight && v.bars[1].frame.height == tall0 && v.bars[1].frame.minX >= 9 && v.bars[1].fittingSize.width - FilmControls.long + FilmControls.least <= v.bars[1].frame.width && v.bars[1].frame.maxX <= v.area.maxX - 9, "with details: \(v.bars[1].frame) needs \(v.bars[1].fittingSize.width) in \(v.area)"); check(ViewerDetails.rows(v.model.picture, Facts()).contains { $0.title == "Kind" && $0.text == "MOV" }, "the kind of a video is told"); await shotIfAllowed("bar-details")
        v.toggleDetails(); m.window.setFrame(CGRect(origin: m.window.frame.origin, size: usual), display: true); await wait(1); check(!v.model.tight, "and back"); key("\u{1b}", 53); await until("closed after the widths") { !v.active }
        // In a list, and in another app
        l.setMode(.list); await wait(0.5); await picture("films-list"); point(0); await until("also in the list") { c.hover.playing }; await shotIfAllowed("films-list-hover"); c.mouseExited(with: e); check(!c.hover.playing, "the pointer left")
        l.setMode(.tiles); await wait(0.3); var asked: (URL, URL)?; FilmApps.asked = { asked = ($0, $1) }; defer { FilmApps.asked = nil }
        l.setVideoApp("com.apple.QuickTimePlayerX"); click(c, middle(0)); check(asked?.0 == wide.url && asked?.1.lastPathComponent == "QuickTime Player.app" && !v.active, "the chosen app: \(String(describing: asked))"); asked = nil
        click(c, middle(3)); await until("a picture opens here") { v.active && !v.moving }; check(asked == nil, "not there"); key("\u{1b}", 53); await until("closed again") { !v.active }
        l.setVideoApp("org.example.gone"); click(c, middle(0)); await until("without that app here") { v.active && !v.moving }; check(asked == nil, "nothing was asked"); key("\u{1b}", 53); await until("closed once more") { !v.active }; l.setVideoApp("")
        check(!FilmApps.all.isEmpty && !FilmApps.all.contains { $0.id == Bundle.main.bundleIdentifier }, "apps to choose from: \(FilmApps.all.map(\.name))")
        let other = m.menu(for: 0).items.first { $0.title == "Open in Another App" }?.submenu, names = other?.items.map(\.title) ?? []
        check(names.first?.hasSuffix(" (default)") == true && names.last == "Another App…" && Set(names.filter { !$0.isEmpty }).count == names.filter { !$0.isEmpty }.count, "apps to open it in: \(names)")
        check(!FilmApps.all.contains { $0.id == "com.apple.iBooksX" } && !names.contains { $0.hasPrefix("Books") }, "no reader of books: \(names)")
        l.setVideoApp("com.apple.QuickTimePlayerX"); let quick = m.menu(for: 0).items.first { $0.title == "Open in Another App" }?.submenu; check(quick?.items.first?.title == "QuickTime Player (default)" && quick?.items.filter { $0.title.hasPrefix("QuickTime Player") }.count == 1, "the chosen one is on top: \(quick?.items.map(\.title) ?? [])")
        asked = nil; quick?.performActionForItem(at: 0); check(asked?.0 == wide.url && asked?.1.lastPathComponent == "QuickTime Player.app", "it opens there: \(String(describing: asked))"); l.setVideoApp("")
        // A disk is ejected while a video on it plays, in its tile and in the viewer
        let disk = out.appendingPathComponent("Disk"), image = out.appendingPathComponent("films.dmg"); try? fm.removeItem(at: disk); try? fm.removeItem(at: image); try! fm.createDirectory(at: disk.appendingPathComponent("DCIM/100TEST"), withIntermediateDirectories: true); defer { try? fm.removeItem(at: disk); try? fm.removeItem(at: image) }
        try! fm.copyItem(at: wide.url, to: disk.appendingPathComponent("DCIM/100TEST/MVI_0001.MOV"))
        func tool(_ a: [String]) async { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); while p.isRunning { await wait(0.05) } }
        await tool(["create", "-srcfolder", disk.path, "-volname", "FILMCARD", "-fs", "MS-DOS", "-ov", image.path]); m.followDevices(); await wait(0.5); let had = l.devices
        for opened in [false, true] {
            await tool(["attach", image.path, "-readonly"]); await until("the disk is noticed") { l.devices.count == had.count + 1 }
            guard let d = l.devices.first(where: { !had.contains($0) }) else { break }
            l.openCard(d.path, name: d.name); await until("its video is read") { l.card?.looking == false && l.count == 1 && l.picture(0)?.length ?? 0 > 0 }; await wait(0.5)
            if opened { m.openPicture(0); await until("open") { v.active && !v.moving }; key(" "); await until("plays from the disk") { player.playing && player.time > 0.2 } } else { point(0); await until("plays in the tile") { c.hover.playing } }
            m.state.eject(d.path); check(!player.opened && !c.hover.playing, "it stops first"); await until("ejected", 20) { !fm.fileExists(atPath: d.path) && l.devices == had }; await until("and told") { m.state.note.contains("can be safely removed") }
        }
        l.removeFolder(dir.path); await until("as before") { l.total == before && !l.scanning }; l.scope = "all"; l.setSort(Sorting(rawValue: was.sort) ?? .taken); l.setAscending(was.ascending); l.setGroup(Grouping(rawValue: was.group) ?? .none); l.setMode(TileLayout.Mode(rawValue: was.mode) ?? .tiles)
    }
    /// A made up card, with the real service and the real window. BAMBOO_VIDEO=<file> puts a video on it.
    private func importing() async {
        let fm = FileManager.default, card = out.appendingPathComponent("CARD"), dcim = card.appendingPathComponent("DCIM/100TEST"), to = out.appendingPathComponent("Imported")
        try? fm.removeItem(at: card); try? fm.removeItem(at: to); try! fm.createDirectory(at: dcim, withIntermediateDirectories: true); try! fm.createDirectory(at: to, withIntermediateDirectories: true)
        // The check of the data in the sandbox
        var sample: [String: URL] = [:]
        for i in 0..<l.count { let p = l.picture(i)!; if p.bytes > 60_000, sample[p.kind] == nil { sample[p.kind] = p.url } }
        if let f = ProcessInfo.processInfo.environment["BAMBOO_VIDEO"] { sample["mov"] = URL(fileURLWithPath: f) }
        for kind in ["jpg", "heic", "png", "mov"] {
            guard let u = sample[kind] else { check(false, "no large sample of \(kind)"); continue }
            let data = try! Data(contentsOf: u), bad = out.appendingPathComponent("bad." + kind), r = reader
            var broken = data; broken.replaceSubrange(data.count / 2..<data.count / 2 + 12_000, with: Data(count: 12_000)); try! broken.write(to: bad)
            let said = await Task.detached { (r.check(u.path, kind: kind), r.check(bad.path, kind: kind)) }.value
            check(said == (.whole, .damaged), "\(kind) in the sandbox: \(said)"); try? fm.removeItem(at: bad)
        }
        // Different pictures: the library must not know them.
        var n = 0; let films = sample["mov"] == nil ? 0 : 1
        for i in 0..<l.count where n < 14 { let p = l.picture(i)!; guard p.kind == "jpg", p.readable, var d = try? Data(contentsOf: p.url) else { continue }; n += 1; d.append(UInt8(n)); try! d.write(to: dcim.appendingPathComponent(String(format: "IMG_%04d.JPG", n))) }
        try! fm.copyItem(at: l.picture(0)!.url, to: dcim.appendingPathComponent("KNOWN.\(l.picture(0)!.url.pathExtension)"))
        if let v = sample["mov"] { try! fm.copyItem(at: v, to: dcim.appendingPathComponent("MVI_0001.MOV")) }
        let state = { (fm.enumerator(atPath: card.path)!.allObjects as! [String]).sorted().map { "\($0) \((try! fm.attributesOfItem(atPath: card.path + "/" + $0))[.modificationDate]!)" } }, before = state(), total = l.total
        l.openCard(card.path, name: "EOS_DIGITAL"); await until("the card is read") { l.card?.looking == false }
        await wait(1.5)
        check(l.count == n + films + 1 && l.selection.count == n + films && l.card!.known.count == 1 && l.total == total, "\(l.count) on the card, \(l.selection.count) new"); await picture("import-card"); await shotIfAllowed("import-card")
        check(m.menu(for: 0).items.map(\.title) == ["Open", "", "Export…", "Show in Finder", "Copy"], "nothing in the menu changes the card: \(m.menu(for: 0).items.map(\.title))")
        m.gallery.takeKeys(); key("\u{7f}", 51); key("r"); l.clearSelection(); m.gallery.touch(0); await until("opened") { m.viewer.active && !m.viewer.moving }; key("\u{7f}", 51); key("e"); await wait(0.5); check(m.viewer.editor == nil, "no editor"); await shotIfAllowed("import-viewer"); key("\u{1b}", 53); await until("closed") { !m.viewer.active }
        check(state() == before, "the card is as it was"); l.selectNew()
        let old = UserDefaults.standard.string(forKey: "importFolder"); UserDefaults.standard.set(to.path, forKey: "importFolder"); defer { UserDefaults.standard.set(old, forKey: "importFolder") }
        m.importChosen(); await until("the sheet") { m.window.attachedSheet != nil }; await wait(0.4); await sheet("import-sheet")
        let d = ImportDialog(l)!; m.window.endSheet(m.window.attachedSheet!); d.folder = to.path; d.folders = .day
        let two = out.appendingPathComponent("Second"); try? fm.removeItem(at: two); try! fm.createDirectory(at: two, withIntermediateDirectories: true); defer { for k in ["importSecond", "importNames", "importPattern"] { UserDefaults.standard.removeObject(forKey: k) } }
        d.second = two.path; d.names = .date; d.album = -1; check(d.problem != nil, "an album needs a name"); d.newAlbum = "Trip"; d.names = .custom; d.pattern = "Tour"; d.add(.date); d.add(.number); check(d.pattern == "Tour_[Date]_[Photo Number]" && d.plan.pattern == "Tour_{date}_{number}" && ImportDialog.shown(d.plan.pattern) == d.pattern, "a name put together: \(d.pattern)"); d.show(over: m.window); await wait(0.6); await sheet("import-sheet-all"); d.names = .date; check(m.window.attachedSheet!.frame.height < 760, "it fits: \(m.window.attachedSheet!.frame.size)")
        check(d.problem == nil && d.joins, "it can begin: \(d.problem ?? "")"); var got: Library.Report?; let show = l.onImported; l.onImported = { got = $0; show?($0) }; defer { l.onImported = show }; d.close(true)
        check(l.importing != nil, "it runs"); await until("the summary", 60) { m.window.attachedSheet != nil && l.importing == nil }; await wait(0.4); await sheet("import-report")
        if var r = got {
            var t = ReportText(r); check(t.title == "Done" && t.lines.isEmpty && t.names.isEmpty && t.good, "all is well, and one word says so: \(t)")
            r.others = ["wav": 2]; t = ReportText(r); check(t.title == "Done" && t.lines.count == 1 && t.lines[0].hasSuffix("WAV") && !t.good && !t.trouble, "what stays is told: \(t)")
        } else { check(false, "a report") }
        let files = (fm.enumerator(atPath: to.path)!.allObjects as! [String]).filter { ["jpg", "mov"].contains(($0 as NSString).pathExtension.lowercased()) }
        check(files.count == n + (sample["mov"] == nil ? 0 : 1), "\(files.count) files: \(files.prefix(2))"); m.window.endSheet(m.window.attachedSheet!)
        let there = (fm.enumerator(atPath: two.path)!.allObjects as! [String]).filter { ["jpg", "mov"].contains(($0 as NSString).pathExtension.lowercased()) }
        check(there.count == files.count && Set(there) == Set(files) && there.allSatisfy { fm.contentsEqual(atPath: two.path + "/" + $0, andPath: to.path + "/" + $0) }, "the same in the second place: \(there.count)"); check(files.allSatisfy { ($0 as NSString).lastPathComponent.hasPrefix("20") }, "named by date")
        await until("in the library") { l.total == total + n + films && !l.scanning }; check(l.albumTree.contains { $0.name == "Trip" && $0.count == n + films }, "in the new album"); check(state() == before && l.card!.fresh == 0 && l.selection.isEmpty, "all of the card is known now"); await picture("import-after"); await shotIfAllowed("import-after")
        l.closeCard(card.path); check(l.scope == "all" && l.count == total + n + films, "and shown with the others: \(l.scope) \(l.count) of \(total + n), total \(l.total), search “\(l.search)”, filters \(l.limits.active)")
        // A real disk, as a disk image. BAMBOO_CARD=<image with DCIM>
        guard let image = ProcessInfo.processInfo.environment["BAMBOO_CARD"] else { return }
        func tool(_ a: [String]) async { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); while p.isRunning { await wait(0.05) } }
        m.followDevices(); await wait(0.5); let had = l.devices
        await tool(["attach", image, "-readonly"]); await until("the card is noticed") { l.devices.count == had.count + 1 }
        guard let c = l.devices.first(where: { d in !had.contains(d) }) else { return }
        l.openCard(c.path, name: c.name); await until("it is read") { l.card?.looking == false }; check(l.count > 0 && l.card!.fresh > 0, "\(l.count) pictures on it"); await shotIfAllowed("import-device")
        m.state.eject(c.path); check(m.state.note.hasPrefix("Ejecting"), "it is told at once: \(m.state.note)"); m.state.eject(c.path); await until("it is ejected") { !fm.fileExists(atPath: c.path) && l.devices == had }; check(l.card == nil && l.scope == "all", "nothing of it is left"); await until("and told") { m.state.note.contains("can be safely removed") }
        // Pulled out in the middle
        await tool(["attach", image, "-readonly"]); await until("noticed again") { l.devices.count == had.count + 1 }
        l.openCard(c.path, name: c.name); await until("read again") { l.card?.looking == false }
        let away = out.appendingPathComponent("Pulled"); try? fm.removeItem(at: away); try! fm.createDirectory(at: away, withIntermediateDirectories: true)
        let all = l.card!.files, count = l.total; var report: Library.Report?; let tell = l.onImported; l.onImported = { report = $0 }
        l.startImport(Import(source: c.path, folder: away.path), all); await until("some are there") { (l.importing?.files ?? 99) >= 2 }
        await tool(["detach", c.path, "-force"]); await until("the end", 30) { report != nil }; l.onImported = tell
        if let o = report?.outcome {
            check(o.ended == .gone && o.failed.isEmpty && o.done.count >= 2 && o.done.count + o.left == all.count && !report!.allSafe, "pulled out: \(o.ended), \(o.done.count) done, \(o.left) left, \(o.failed.count) failed")
            let there = (fm.enumerator(atPath: away.path)!.allObjects as! [String]).filter { var d: ObjCBool = false; fm.fileExists(atPath: away.path + "/" + $0, isDirectory: &d); return !d.boolValue }
            check(there.count == o.done.count && o.done.allSatisfy { Copies.sum($0.copy, $0.file.bytes, whole: true) { false } == $0.past.whole }, "only whole copies: \(there.count)"); let t = ReportText(report!); check(t.trouble && t.title == "The card was disconnected" && t.lines.count == 2, "and it is told: \(t)"); await until("they are in the library") { l.total == count + o.done.count && !l.scanning }
            ReportSheet(report!).show(over: m.window); await wait(0.5); await sheet("import-report-gone"); if let s = m.window.attachedSheet { m.window.endSheet(s) }
            // Pulled out while it is only looked at
            await tool(["attach", image, "-readonly"]); await until("noticed once more") { l.devices.count == had.count + 1 }
            l.openCard(c.path, name: c.name); await until("some of it is read") { l.card?.files.isEmpty == false }; m.state.note = ""
            await tool(["detach", c.path, "-force"]); await until("it is told that the card is gone") { l.card == nil && l.scope == "all" && m.state.note == "The card was disconnected" }
        }
    }
    private func shotIfAllowed(_ name: String) async { if CGPreflightScreenCaptureAccess() { m.window.alphaValue = 1; await shot(name, 0.3); m.window.alphaValue = 0 } }
    private func sheet(_ name: String) async {
        guard let v = m.window.attachedSheet?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        // Without its window a sheet has no background, and light text would lie on nothing.
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
        v.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); v.bounds.fill() }
        NSGraphicsContext.restoreGraphicsState()
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
    }
    private func editing() async {
        let v = m.viewer, fm = FileManager.default, own = out.appendingPathComponent("edited"), before = l.total
        try? fm.removeItem(at: own); try! fm.createDirectory(at: own, withIntermediateDirectories: true)
        l.scope = "all"; l.setMode(.tiles); l.setGroup(.none)
        let from = (0..<l.count).compactMap { l.picture($0) }.filter { $0.kind == "jpg" && $0.width > 1000 }.sorted { $0.name < $1.name }
        guard let wide = from.first(where: { $0.width > $0.height }), let tall = from.first(where: { $0.width < $0.height }) else { check(false, "samples to edit"); return }
        try! fm.copyItem(atPath: wide.path, toPath: own.path + "/wide.jpg"); try! fm.copyItem(atPath: tall.path, toPath: own.path + "/tall.jpg")
        l.addFolder(own); await until("a folder to edit in") { !l.scanning && l.total == before + 2 }
        l.scope = "folder:" + own.path; await wait(0.3)
        func at(_ n: String) -> Int { (0..<l.count).first { l.picture($0)!.name == n } ?? -1 }
        func now(_ n: String) -> Picture { l.picture(max(0, at(n)))! }
        func saved(_ n: String) -> Edits? { (try? Edits.read(own.path + "/" + n)) ?? nil }
        func drag(_ a: CGPoint, _ b: CGPoint) { let p = v.marks.convert(a, to: nil), q = v.marks.convert(b, to: nil); mouse(.leftMouseDown, p); for k in 1...4 { mouse(.leftMouseDragged, CGPoint(x: p.x + (q.x - p.x) * Double(k) / 4, y: p.y + (q.y - p.y) * Double(k) / 4)) }; mouse(.leftMouseUp, q) }
        let data = try! Data(contentsOf: own.appendingPathComponent("wide.jpg")), w0 = now("wide.jpg").width, h0 = now("wide.jpg").height
        v.open(at("wide.jpg")); await until("the picture is open") { v.active && !v.moving }; await wait(0.4); await picture("edit-viewer")

        key("e", 14); await until("E opens the editor") { v.editor?.ready == true }; await wait(0.5)
        let e = v.editor!
        check(v.marks.picture.maxX <= v.bounds.width - ViewerView.sideWidth && v.marks.picture.minX >= 0, "the picture is beside the panel: \(v.marks.picture)"); await picture("edit-light")
        e.change { $0.look.exposure = 0.6; $0.look.warmth = 25 }; await wait(0.3); await picture("edit-changed")
        check(saved("wide.jpg") == nil, "nothing is written while it is open")
        v.undo(nil); check(e.edits.nothing, "⌘Z in the editor: \(e.edits)"); v.redo(nil); check(e.edits.look.exposure == 0.6, "and again")
        e.begin(); for n in 1...20 { e.change { $0.look.contrast = Double(n) } }; e.end(); e.undo(); check(e.edits.look.contrast == 0, "one pull of a slider is one step")
        key("b", 11); await wait(0.3); check(e.before, "the original is seen"); await picture("edit-before"); key("b", 11); check(!e.before, "and the edited one")
        e.automatic(); await wait(0.5); check(e.edits.look != Edits.Look() && e.edits.look.warmth == 25, "Auto leaves the warmth: \(e.edits.look)"); e.undo()
        // The new ones
        await until("a histogram") { e.histogram.count == 1024 }
        for k in ["editorCurve", "editorShades", "editorDetail"] { UserDefaults.standard.set(true, forKey: k) }
        e.change { $0.look.clarity = 30; $0.look.vibrance = 40; $0.look.curves.all = [.init(x: 0, y: 0), .init(x: 0.3, y: 0.2), .init(x: 0.7, y: 0.82), .init(x: 1, y: 1)]; $0.look.shades = [Edits.Look.Shade](repeating: .init(), count: 8); $0.look.shades[5].lightness = -30 }
        await wait(0.6)
        do {    // the curve under a real mouse, in a window high enough to show it
            let old = m.window.contentLayoutRect.size, points = e.edits.look.curves.all; m.window.setContentSize(CGSize(width: 1280, height: 1560)); await wait(0.8)
            func scroller(_ v: NSView) -> NSScrollView? { v as? NSScrollView ?? v.subviews.lazy.compactMap(scroller).first }
            if let s = scroller(v.editSide) { s.contentView.scroll(to: CGPoint(x: 0, y: 330)); s.reflectScrolledClipView(s.contentView) } else { check(false, "the panel scrolls") }
            await wait(0.5); await picture("edit-panel")
            if let s = scroller(v.editSide) { await wait(0.1); let f = CurveView.frame; check(f.minY > 0 && f.maxY < m.window.contentView!.bounds.height, "the curve is seen: \(f) \(s.documentVisibleRect)") }
            if let s = scroller(v.editSide) { s.contentView.scroll(to: CGPoint(x: 0, y: 720)); s.reflectScrolledClipView(s.contentView); await wait(0.4); await picture("edit-panel-end"); s.contentView.scroll(to: CGPoint(x: 0, y: 330)); s.reflectScrolledClipView(s.contentView); await wait(0.3) }
            let f = CurveView.frame, high = m.window.contentView!.bounds.height
            func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: f.minX + x * f.width, y: high - f.minY - (1 - y) * f.height) }
            func pull(_ a: CGPoint, _ b: CGPoint) async { mouse(.leftMouseDown, a); await wait(0.05); for k in 1...4 { mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * Double(k) / 4, y: a.y + (b.y - a.y) * Double(k) / 4)); await wait(0.03) }; mouse(.leftMouseUp, b); await wait(0.1) }
            await pull(at(0.5, Edits.Look.Curves.line(points)(0.5)), at(0.5, 0.75)); let p = e.edits.look.curves.all
            check(p.count == 5 && abs(p[2].x - 0.5) < 0.03 && abs(p[2].y - 0.75) < 0.03, "a point is added to the line and pulled: \(p) in \(f)")
            e.undo(); check(e.edits.look.curves.all == points, "in one step"); await pull(at(0.5, 0.05), at(0.5, 0.3)); check(e.edits.look.curves.all == points, "a click beside the line does nothing"); m.window.setContentSize(old); await wait(0.5)
        }
        await picture("edit-all"); let set = e.edits.look; e.automatic(); await wait(0.5); check(e.edits.look.curves == set.curves && e.edits.look.shades == set.shades && e.edits.look.clarity == 30 && e.edits.look.vibrance == 40, "Auto leaves the new ones"); e.undo(); e.undo()
        e.picking = true; check(v.marks.hitTest(v.marks.superview!.convert(CGPoint(x: v.marks.picture.midX, y: v.marks.picture.midY), from: v.marks)) === v.marks, "the click goes to the picture"); key("\u{1b}", 53); check(!e.picking && v.editor != nil, "Esc ends the choice of grey only")
        let was = e.edits.look; e.picking = true; let q = CGPoint(x: v.marks.picture.midX, y: v.marks.picture.midY); drag(q, q); check(!e.picking, "one click"); await wait(0.4); check(e.edits.look != was || m.state.note == "That place is too dark or too bright to tell", "the click sets warmth and tint, or says why not: \(e.edits.look.warmth) \(m.state.note)"); if e.edits.look != was { e.undo() }; check(e.edits.look == was, "one step back")
        for k in ["editorCurve", "editorShades", "editorDetail"] { UserDefaults.standard.removeObject(forKey: k) }

        for own in [1.5, 1.49993, 0.75, 1, 1.7] { let s = EditorPanel.shapes(own).map(\.ratio); check(Set(s).count == 10 && s.allSatisfy { a in s.filter { EditorPanel.same(a, $0) }.count == 1 }, "each shape has its own value: \(own)") }
        e.mode = .crop; await wait(0.5); await picture("edit-crop")
        var r = v.marks.picture; drag(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + r.width * 0.25, y: r.minY + r.height * 0.2)); await wait(0.1)
        check(abs(e.edits.crop.x - 0.25) < 0.02 && abs(e.edits.crop.y - 0.2) < 0.02 && abs(e.edits.crop.x + e.edits.crop.w - 1) < 1e-9, "a corner is pulled: \(e.edits.crop)")
        e.setRatio(1); let t = e.edits.result(e.size); check(abs(t.width - t.height) <= 1, "square: \(t)")
        drag(CGPoint(x: r.midX, y: r.midY), CGPoint(x: r.midX - r.width, y: r.midY)); check(e.edits.crop.x == 0, "it is moved, but not out: \(e.edits.crop)")
        e.straighten(8); await wait(0.2); check(Edits.filled(e.edits.crop, 8, e.edits.turned(e.size)), "straightened without empty corners"); await picture("edit-straighten")
        let kept = e.edits.crop; e.straighten(0); check(abs(e.edits.crop.w - kept.w) > 0 || kept == e.edits.crop, "the crop comes back"); e.straighten(4)
        let once = await stretched(v) { e.turn(clockwise: true) } done: { v.showing.map { $0.width < $0.height } ?? false }; check(once.0 == 0 && once.1 == 1, "a turn in the editor is one change too: \(once)")
        await wait(0.5); r = v.marks.picture; check(r.width < r.height, "turned in the editor: \(r)"); await picture("edit-turned"); e.turn(clockwise: false)
        key("\u{1b}", 53); check(e.mode == .light && v.editor != nil, "Esc leaves the crop first"); await wait(0.5); await picture("edit-cropped")

        e.mode = .cover; await wait(0.4); r = v.marks.picture
        drag(CGPoint(x: r.minX + r.width * 0.3, y: r.minY + r.height * 0.3), CGPoint(x: r.minX + r.width * 0.5, y: r.minY + r.height * 0.45)); check(e.edits.covers.count == 1 && e.picked == 0, "a part is covered")
        e.pixels = true; drag(CGPoint(x: r.minX + r.width * 0.6, y: r.minY + r.height * 0.6), CGPoint(x: r.minX + r.width * 0.8, y: r.minY + r.height * 0.8)); await wait(0.4); await picture("edit-cover")
        key("\u{7f}", 51); check(e.edits.covers.count == 1 && l.total == before + 2, "Delete takes the cover, not the picture")
        let made = e.edits, size = e.edits.result(e.size)
        key("\u{1b}", 53); key("\u{1b}", 53); check(v.editor == nil && v.active, "Esc closes the editor, not the picture")
        await until("the edits are written") { saved("wide.jpg") == made && now("wide.jpg").edited > 0 }
        check(now("wide.jpg").width == Int(size.width) && now("wide.jpg").height == Int(size.height), "the index has the new size"); check(try! Data(contentsOf: own.appendingPathComponent("wide.jpg")) == data, "the original is untouched")
        await wait(0.8); await picture("edit-done")
        func ratio(_ i: CGImage) -> Double { Double(i.width) / Double(i.height) }
        let shape: Double = v.showing.map(ratio) ?? 0, wanted: Double = size.width / size.height
        check(abs(shape - wanted) < 0.02, "the viewer shows the edited one: \(shape) \(wanted)")

        // Edits are kept when the next picture is opened, and that one is edited then
        key("e", 14); await until("open again") { v.editor?.ready == true }; v.editor!.change { $0.look.saturation = -100 }
        if at("wide.jpg") == 0 { key(right, 124) } else { key(left, 123) }; await until("the next one is edited") { v.editor?.ready == true && v.editor!.picture.name == "tall.jpg" }
        await until("and the last one is kept") { saved("wide.jpg")?.look.saturation == -100 }; check(v.editor!.edits.nothing, "the next one starts without edits"); await wait(0.4); await picture("edit-tall")
        v.editor!.revert(); v.endEditing(); await wait(0.4); check(saved("tall.jpg") == nil, "nothing changed, nothing written")
        await until("the large picture is there") { v.sharp }
        let still = await stretched(v) { key("r", 15) } done: { v.showing.map { $0.width > $0.height } ?? false }; check(still.0 == 0 && still.1 == 1, "a turn is one change, never the old picture in the new shape: \(still)")
        check(now("tall.jpg").width > now("tall.jpg").height, "R turns"); await wait(0.6); await picture("edit-rotated"); check(saved("tall.jpg") == nil, "by the mark in the file")
        v.close(); await until("closed") { !v.active }; await wait(0.3); await picture("edit-tiles")
        let shown = m.thumbs.cached(now("wide.jpg"), 320) ?? m.thumbs.cached(now("wide.jpg"), 640); let small: Double = shown.map(ratio) ?? now("wide.jpg").aspect; check(abs(small - now("wide.jpg").aspect) < 0.03, "the small picture is edited too")

        // The menu and the bar
        let menu = m.menu(for: at("wide.jpg")), names = menu.items.map(\.title); func bare(_ x: NSMenu) -> [String] { x.items.flatMap { i in (i.isSeparatorItem || i.image != nil ? [] : [i.title]) + (i.submenu.map(bare) ?? []) } }
        check(["Edit", "Rotate Left", "Rotate Right", "Resize…", "Convert…", "Export…", "Revert to Original"].allSatisfy(names.contains) && bare(menu).isEmpty, "the menu has them, with icons: \(names) \(bare(menu))")
        l.selectAll(); await wait(0.3); await picture("edit-selected")
        for (k, n) in [(Making.Kind.resize, "resize"), (.convert, "convert"), (.export, "export")] {
            m.make(k, nil); await until("\(n) asks") { m.window.attachedSheet != nil }; await wait(0.8); if let c = m.window.attachedSheet?.contentView, let r = c.bitmapImageRepForCachingDisplay(in: c.bounds) { c.cacheDisplay(in: c.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("edit-\(n).png")) }
            if let s = m.window.attachedSheet { check(s.frame.height < 760 && s.frame.width < 480, "\(n) fits: \(s.frame.size)"); m.window.endSheet(s) }; await until("closed") { m.window.attachedSheet == nil }
        }
        l.make(Making(kind: .convert, encoding: Encoding(format: .heic))); await until("two are converted", 30) { l.count == 4 && l.work == nil }; check(m.state.note == "2 pictures saved", "told: \(m.state.note)")
        l.clearSelection(); l.make(Making(kind: .resize, size: .percent(25), replace: true), at("wide.jpg")); await until("replaced", 30) { now("wide.jpg").width == max(1, Int((size.width / 4).rounded())) }
        await until("with a way back") { m.state.noteUndo }; await wait(0.2); await picture("edit-replaced"); m.undoTrash(); await until("the original is back") { now("wide.jpg").width == Int(size.width) }
        check(try! Data(contentsOf: own.appendingPathComponent("wide.jpg")) == data, "byte for byte")
        l.revert(at("wide.jpg")); await until("reverted") { now("wide.jpg").width == w0 && now("wide.jpg").height == h0 && saved("wide.jpg") == nil }
        // Details
        do {
            check(!l.settings.map, "no map before it is asked for")
            let a = l.createAlbum("In the details", parent: 0); l.addToAlbum(a, at("wide.jpg")); check(l.albums(of: now("wide.jpg").id).map(\.name).contains("In the details") && !l.albums(of: now("tall.jpg").id).map(\.name).contains("In the details"), "its albums")
            // A picture with all of it
            let d = CGImageDestinationCreateWithURL(own.appendingPathComponent("placed.jpg") as CFURL, "public.jpeg" as CFString, 1, nil)!, i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(own.appendingPathComponent("tall.jpg") as CFURL, nil)!, 0, nil)!
            CGImageDestinationAddImage(d, i, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifFNumber: 2.8, kCGImagePropertyExifExposureTime: 0.004, kCGImagePropertyExifISOSpeedRatings: [200], kCGImagePropertyExifFocalLength: 35, kCGImagePropertyExifLensModel: "Test 35mm", kCGImagePropertyExifFlash: 1] as [CFString: Any], kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 50.0875, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 14.4213, kCGImagePropertyGPSLongitudeRef: "E"] as [CFString: Any]] as CFDictionary); CGImageDestinationFinalize(d)
            l.rescan(); await until("one more") { at("placed.jpg") >= 0 && !l.scanning }; l.addToAlbum(a, at("placed.jpg"))
            let f = Facts.read(now("placed.jpg"), with: reader); check(f.exposure == "f/2.8 · 1/250 s · ISO 200 · 35 mm" && f.lens == "Test 35mm" && f.flash && f.placeText == "50.0875° N, 14.4213° E", "read through the decoder: \(f)")
            v.open(at("placed.jpg")); await until("open with a place") { v.active && !v.moving }; v.toggleDetails(); await wait(1.2); await picture("details"); await shotIfAllowed("details"); check(!l.settings.map, "looking at the details does not turn the map on")
            for yes in [false, true] { MapConsent.ask(l, in: m.window); await until("the app asks first") { m.window.attachedSheet != nil }; check(!l.settings.map, "nothing before the answer"); await shotIfAllowed("map-question"); if let s = m.window.attachedSheet { m.window.endSheet(s, returnCode: yes ? .alertFirstButtonReturn : .alertSecondButtonReturn) }; await until("answered") { m.window.attachedSheet == nil }; await wait(0.2); check(l.settings.map == yes, "the answer counts: \(yes)") }
            await wait(3); await shotIfAllowed("details-map")
            // The large map: two at one spot, one in another town and one far away
            let far = [("near 1.jpg", 50.08751, 14.42131), ("near 2.jpg", 50.08751, 14.42131), ("town.jpg", 50.0385, 15.7792), ("south.jpg", -33.86, 151.21)]
            for (n, a, b) in far { let d = CGImageDestinationCreateWithURL(own.appendingPathComponent(n) as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, i, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: abs(a), kCGImagePropertyGPSLatitudeRef: a < 0 ? "S" : "N", kCGImagePropertyGPSLongitude: b, kCGImagePropertyGPSLongitudeRef: "E"] as [CFString: Any]] as CFDictionary); CGImageDestinationFinalize(d) }
            l.rescan(); await until("the placed ones are in the library") { at("south.jpg") >= 0 && !l.scanning }
            m.showMap(CLLocationCoordinate2D(latitude: 50.0875, longitude: 14.4213)); guard let big = m.map else { check(false, "the large map"); return }
            await until("all places are read", 60) { l.placesToRead == 0 && l.placed.count >= 5 }; await wait(3)
            check(big.frame == m.window.contentView!.bounds && m.window.firstResponder === big, "over the whole window"); check(big.groups.first?.ids.count == 3, "three at one spot are one: \(big.groups.map(\.ids.count))"); await shotIfAllowed("map-large")
            key("\u{7f}", 51); await wait(0.2); check(l.index(of: now("placed.jpg").id) != nil && m.map != nil, "keys do not reach the picture below")
            big.map.region = MKCoordinateRegion(center: .init(latitude: 50.06, longitude: 15.1), latitudinalMeters: 150_000, longitudinalMeters: 150_000); await wait(2); check(big.groups.map(\.ids.count) == [3, 1], "two towns: \(big.groups.map(\.ids.count))"); await shotIfAllowed("map-towns")
            if let g = big.groups.first { big.pick(g, big.map); await wait(0.6); check(big.listed || big.map.region.span.latitudeDelta < 0.5, "a group is parted or listed"); await shotIfAllowed("map-group") }
            big.map.region = MKCoordinateRegion(center: .init(latitude: 50.0385, longitude: 15.7792), latitudinalMeters: 5000, longitudinalMeters: 5000); await wait(1.5)
            if let g = big.groups.first(where: { $0.ids == [now("town.jpg").id] }) { big.pick(g, nil); await wait(0.8); check(m.map == nil && v.active && v.model.picture?.name == "town.jpg", "one opens: \(v.model.picture?.name ?? "")") } else { check(false, "the single one") }
            m.showMap(CLLocationCoordinate2D(latitude: 50, longitude: 14)); await wait(0.5); key("\u{1b}", 53); check(m.map == nil && v.active && v.model.details, "Esc closes only the map")
            m.showMap(CLLocationCoordinate2D(latitude: 50, longitude: 14)); await wait(0.3); l.setMap(false); await until("switched off, it closes") { m.map == nil }
            for (n, _, _) in far { try? fm.removeItem(at: own.appendingPathComponent(n)) }; l.rescan(); await until("they are gone") { at("south.jpg") < 0 && !l.scanning }
            l.setMap(false); await wait(0.3); check(!l.settings.map, "and off again")
            v.show("album:\(a)"); await until("closed into the album") { !v.active }; check(l.scope == "album:\(a)" && l.count == 2, "the album is shown: \(l.scope)")
            l.deleteAlbum(a); l.scope = "folder:" + own.path; await wait(0.3); try? fm.removeItem(at: own.appendingPathComponent("placed.jpg")); l.rescan(); await until("and gone") { !l.scanning && at("placed.jpg") < 0 }
        }
        l.setTheme("light"); await wait(0.3); v.open(at("wide.jpg")); await until("open") { v.active && !v.moving }; v.edit(); await until("ready") { v.editor?.ready == true }; await wait(0.6); await picture("edit-day")
        m.window.setContentSize(CGSize(width: 800, height: 520)); await wait(0.5); await picture("edit-small"); m.window.setContentSize(CGSize(width: 1280, height: 800)); v.close(); await until("closed") { !v.active }; check(v.editor == nil, "and the editor with it"); l.setTheme("system")
        l.scope = "all"; l.removeFolder(own.path); await wait(0.3); try? fm.removeItem(at: own)
    }

    private func shot(_ name: String, _ after: Double = 0.7, _ w: NSWindow? = nil) async {
        await wait(after)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\((w ?? m.window).windowNumber)", out.appendingPathComponent(name + ".png").path]
        try? p.run()
        while p.isRunning { await wait(0.02) }
    }
    private func front(_ name: String) async {
        await wait(0.6)
        let f = m.window.frame, p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-R\(Int(f.minX)),\(Int(NSScreen.screens[0].frame.height - f.maxY)),\(Int(f.width)),\(Int(f.height))", out.appendingPathComponent(name + ".png").path]
        try? p.run()
        while p.isRunning { await wait(0.02) }
    }
    private func grab(_ name: String) async {
        guard let v = m.window.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
    }
}
extension Library { func setGroupForTest(_ g: Grouping) async { setGroup(g) } }
#endif
