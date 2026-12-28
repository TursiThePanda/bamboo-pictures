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
        await l.setGroupForTest(.month); await picture("tiles-month")
        for mode in [TileLayout.Mode.squares, .list, .film] { l.setMode(mode); await picture("\(mode.rawValue)") }
        l.setMode(.tiles); l.setGroup(.none)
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
            m.window.alphaValue = 1; m.window.orderBack(nil)
            l.toggle(1, range: false); await shot("real-selected"); l.clearSelection()
            l.setTheme("light"); await shot("real-light"); l.setTheme("dark")
            m.viewer.open(5); await wait(0.1); await shot("real-opening", 0); await wait(1); m.viewer.toggleDetails(); await wait(0.1); await shot("real-details-moving", 0); m.viewer.toggleFilm(); await shot("real-viewer", 1.2); m.viewer.zoom(by: 3, at: CGPoint(x: 400, y: 300)); await shot("real-viewer-zoomed"); m.viewer.zoom(by: 0.1, at: .zero)
            l.setTheme("light"); await shot("real-viewer-light"); m.viewer.toggleFilm(); l.setTheme("system")
            m.viewer.close(); await until("closed") { !v.active }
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
        check(hit(640, 24) === v && hit(640, 4) is DragStrip, "the picture takes clicks at the top")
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
        for _ in 0..<5 { key(right, 124) }
        await wait(0.3)
        key("\u{1b}", 53); await wait(0.1); await grab("closing")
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
        m.state.setTileSize(1.5); m.state.setGap(12); check(l.input.size == 1.5 && l.margin == 20 && l.input.gap == 12, "sliders change the tiles")
        m.state.setTileSize(1); m.state.setGap(6)
        w.window.close()
        l.setTheme("dark"); await picture("dark"); l.setTheme("light"); await picture("light"); l.setTheme("system")
        l.setGroup(.year); l.setMode(.film); await picture("film-year")
        click(g, CGPoint(x: g.bounds.midX, y: 300)); await until("the film strip opens") { v.active && !v.moving }
        key("\u{1b}", 53); await until("and closes") { !v.active }
    }
    private func shot(_ name: String, _ after: Double = 0.7, _ w: NSWindow? = nil) async {
        await wait(after)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\((w ?? m.window).windowNumber)", out.appendingPathComponent(name + ".png").path]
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
