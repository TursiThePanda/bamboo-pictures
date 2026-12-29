#if TESTING
import AppKit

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
        l.setMode(.tiles); l.setGroup(.folder); check(l.layout.headings.count > 1, "groups by folder"); await picture("tiles-folder")
        do { // the title of a group stays at the top until the next one comes
            let g = m.gallery, size = l.input.size; l.setTileSize(2.4); await wait(0.2)
            func scroll(_ y: Double) async { g.pane.contentView.scroll(to: CGPoint(x: 0, y: y)); await wait(0.1) }
            func said() -> String { g.sticky.title.string as? String ?? "" }
            await scroll(0); let h = l.layout.headings; check(g.sticky.isHidden, "at the start each title is in its place")
            await scroll(h[0].pos + 60); check(!g.sticky.isHidden && g.sticky.frame.minY == 0 && said() == l.headingTitle(h[0]), "the title stays: \(said())"); await picture("sticky")
            check(g.sticky.title.superlayer!.convert(g.sticky.title.frame.origin, to: g.sticky.layer!).y == (g.sticky.layer!.contentsAreFlipped() ? 8 : 4) && g.sticky.title.superlayer!.contentsAreFlipped(), "the title stands where the usual one does")
            let under = CGPoint(x: 200, y: g.pane.contentView.bounds.minY + 16); check(g.canvas.index(at: under) == nil && l.layout.index(at: under) != nil, "a click on it does not reach the picture under it")
            await scroll(h[1].pos - 8 - 16); check(g.sticky.frame.minY == -16 && said() == l.headingTitle(h[0]), "the next one pushes it: \(g.sticky.frame)"); await picture("sticky-push")
            await scroll(h[1].pos); check(g.sticky.frame.minY == 0 && said() == l.headingTitle(h[1]), "and takes its place: \(said())")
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
        check(Set(heights.filter { abs($0 - heights[0]) > 2 && abs($0 - w.window.frame.height) > 2 }).count >= 3, "the height changes smoothly: \(heights)"); await shot("settings-folders", 0.8, w.window); w.window.alphaValue = 0
        let top = w.window.frame.maxY; w.select(0); await wait(0.5); check(w.window.frame.height == tall && abs(w.window.frame.maxY - top) < 1, "and back, the top edge stays: \(w.window.frame.height) of \(tall)"); w.select(1); await wait(0.5)
        check(w.window.frame.width == SettingsWindow.width && tall > 250 && w.window.frame.height != tall, "the window is as tall as the tab: \(tall) \(w.window.frame)")
        check(w.window.title == "Folders", "the window is named after the tab: \(w.window.title)")
        check(m.frosts.allSatisfy { $0.veiled > 0.2 && $0.veiled < 0.5 }, "the glass is veiled a little"); l.setGlass(0); check(m.frosts.allSatisfy { $0.veiled == 1 }, "transparency 0 is a solid window")
        l.setGlass(1); check(m.frosts.allSatisfy { $0.veiled == 0 }, "and 100 the bare glass"); l.setGlass(0.61); check(l.settings.glass == 0.6, "the slider catches on the usual value")
        m.state.setTileSize(1.5); m.state.setGap(12); check(l.input.size == 1.5 && l.margin == 20 && l.input.gap == 12, "sliders change the tiles")
        m.state.setTileSize(1); m.state.setGap(6)
        w.window.close()
        // Help
        let book = HelpWindow.shared.book
        HelpWindow.shared.show("README"); let h = HelpWindow.shared.window!; h.alphaValue = 0; h.orderBack(nil)
        check(book.pages.map(\.id) == ["README", "start", "browse", "viewer", "edit", "albums", "files", "shortcuts", "problems"], "the pages of the help: \(book.pages.map(\.id))")
        check(book.pages.allSatisfy { !$0.title.isEmpty && $0.blocks.count > 3 && !$0.plain.contains("Ctrl") }, "with titles, text and the keys of the Mac")
        book.search = "smart star"; check(book.found.map(\.id) == ["albums"] || book.found.contains { $0.id == "albums" } && book.found.count < 4, "search in it: \(book.found.map(\.id))"); book.search = ""
        for lang in Words.languages { let p = HelpPage.all(lang.code); check(p.count == 9 && !p.contains { $0.plain.contains("Ctrl") || $0.plain.contains("Strg") }, "help in \(lang.code)") }
        check(NSApp.helpMenu?.items.count == 2, "it is in the menu")
        h.alphaValue = 1; await shot("help", 0.8, h); book.page = "albums"; await shot("help-albums", 0.6, h); h.alphaValue = 0; h.close()
        l.setTheme("dark"); await picture("dark"); l.setTheme("light"); await picture("light"); l.setTheme("system")
        l.setGroup(.year); l.setMode(.film); await picture("film-year")
        click(g, CGPoint(x: g.bounds.midX, y: 300)); await until("the film strip opens") { v.active && !v.moving }
        key("\u{1b}", 53); await until("and closes") { !v.active }
        await outside()
        await copies()
        await editing()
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
            e.change { $0.look.exposure = 0.35; $0.look.shadows = 30; $0.look.contrast = 12; $0.look.warmth = 18; $0.look.saturation = 10 }; await take("editor", 1.2)
            e.mode = .crop; e.setRatio(1.5); e.straighten(-2.5); await take("editor-crop", 1.2)
            e.mode = .light; e.revert(); v.close(); await wait(0.6)
        }
        if ProcessInfo.processInfo.environment["BAMBOO_SHOTS"] == "editor" { await wait(1.5); await editor(); behind.close(); m.window.alphaValue = 0; return }
        await wait(2)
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
        behind.close(); m.window.alphaValue = 0
    }

    /// With --language: only pictures, to see that the texts fit.
    private func language() async {
        let w = m.settings, book = HelpWindow.shared.book
        l.setGroup(.month); l.setGap(0); l.toggle(1, range: false); await picture("selected"); l.clearSelection()
        m.state.openSettings(); w.window.orderBack(nil); await shot("settings-view", 0.6, w.window); w.select(1); await shot("settings-folders", 0.8, w.window); w.window.close()
        l.filter.shape = "landscape"; m.window.alphaValue = 1; m.state.filtering = true; await wait(0.8)
        if let pop = NSApp.windows.first(where: { $0 !== m.window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) { await shot("filters", 0.3, pop) }
        m.state.filtering = false; await wait(0.4); m.window.alphaValue = 0; l.filter = Filter()
        m.viewer.open(5); await wait(0.8); m.viewer.toggleDetails(); await picture("details"); m.viewer.edit(); await wait(1); await picture("edit-light"); m.viewer.editor?.mode = .crop; await wait(0.5); await picture("edit-crop"); m.viewer.editor?.mode = .cover; await wait(0.5); await picture("edit-cover"); m.viewer.close(); await wait(0.5)
        l.toggle(1, range: false)
        for k in [Making.Kind.resize, .convert, .export] { m.make(k, nil); await wait(0.8); if let s = m.window.attachedSheet { if let c = s.contentView, let r = c.bitmapImageRepForCachingDisplay(in: c.bounds) { c.cacheDisplay(in: c.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("edit-\(k.rawValue).png")) }; m.window.endSheet(s) }; await wait(0.5) }
        l.clearSelection()
        HelpWindow.shared.show("shortcuts"); let h = HelpWindow.shared.window!; h.orderBack(nil); await shot("help", 0.8, h); h.close()
        check(book.pages.count == 9 && l.count > 0, "in \(Words.shared.language)")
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

        for own in [1.5, 1.49993, 0.75, 1, 1.7] { let s = EditorPanel.shapes(own).map(\.ratio); check(Set(s).count == 10 && s.allSatisfy { a in s.filter { EditorPanel.same(a, $0) }.count == 1 }, "each shape has its own value: \(own)") }
        e.mode = .crop; await wait(0.5); await picture("edit-crop")
        var r = v.marks.picture; drag(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + r.width * 0.25, y: r.minY + r.height * 0.2)); await wait(0.1)
        check(abs(e.edits.crop.x - 0.25) < 0.02 && abs(e.edits.crop.y - 0.2) < 0.02 && abs(e.edits.crop.x + e.edits.crop.w - 1) < 1e-9, "a corner is pulled: \(e.edits.crop)")
        e.setRatio(1); let t = e.edits.result(e.size); check(abs(t.width - t.height) <= 1, "square: \(t)")
        drag(CGPoint(x: r.midX, y: r.midY), CGPoint(x: r.midX - r.width, y: r.midY)); check(e.edits.crop.x == 0, "it is moved, but not out: \(e.edits.crop)")
        e.straighten(8); await wait(0.2); check(Edits.filled(e.edits.crop, 8, e.edits.turned(e.size)), "straightened without empty corners"); await picture("edit-straighten")
        let kept = e.edits.crop; e.straighten(0); check(abs(e.edits.crop.w - kept.w) > 0 || kept == e.edits.crop, "the crop comes back"); e.straighten(4)
        e.turn(clockwise: true); await wait(0.5); r = v.marks.picture; check(r.width < r.height, "turned in the editor: \(r)"); await picture("edit-turned"); e.turn(clockwise: false)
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
        key("r", 15); await until("R turns") { now("tall.jpg").width > now("tall.jpg").height }; await wait(0.6); await picture("edit-rotated"); check(saved("tall.jpg") == nil, "by the mark in the file")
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
