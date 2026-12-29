import AppKit
import Combine
import SwiftUI

final class FlippedView: NSView {
    var onLayout: (() -> Void)?
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); onLayout?() }
}
/// Moves the window, which has no title bar to take it by.
final class DragStrip: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) } }
}
/// The edge of the left panel: dragging it changes the width, a double click brings the usual one back.
final class Edge: NSView {
    var width: () -> Double = { 0 }, change: (Double) -> Void = { _ in }
    private var from = 0.0, grab = 0.0
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { change(232) }; from = width(); grab = e.locationInWindow.x }
    override func mouseDragged(with e: NSEvent) { change(from + e.locationInWindow.x - grab) }
}
/// Nothing in it reacts to the mouse unless it offers Undo.
final class QuietHost: NSHostingView<NoteView> {
    override func hitTest(_ point: NSPoint) -> NSView? { rootView.state.noteUndo && !rootView.state.note.isEmpty ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

@MainActor
final class MainWindow: NSObject, NSWindowDelegate, GalleryHost, ViewerHost, NSMenuItemValidation {
    /// Never so wide that the pictures have no room; the wish stays for a larger window.
    var panelWidth: Double { min(library.settings.panelWidth, root.bounds.width - 480) }
    let edge = Edge()
    let library: Library, thumbs: Thumbs, state = WindowState()
    let window: NSWindow
    private(set) lazy var settings = SettingsWindow(library: library, state: state)
    let gallery: GalleryView, viewer: ViewerView
    private let root = FlippedView(), side = Frost(Frost.text), back = Frost(Frost.open), black = NSView()
    private let bar: Floating, note: QuietHost, empty: Floating, workBar: Floating
    let copyBar: Floating
    private let panelStrip = DragStrip(), topStrip = DragStrip()
    private var bag: Set<AnyCancellable> = []
    private var panelHidden = false, panel = NSView()

    init(library: Library, thumbs: Thumbs) {
        self.library = library
        self.thumbs = thumbs
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        gallery = GalleryView(library: library, thumbs: thumbs)
        viewer = ViewerView(library: library, thumbs: thumbs)
        bar = Floating(SelectionBar(library: library).environmentObject(state))
        copyBar = Floating(CopyBar(library: library).environmentObject(state))
        workBar = Floating(WorkBar(library: library))
        note = QuietHost(rootView: NoteView(state: state))
        empty = Floating(EmptyNote(library: library, state: state))
        super.init()
        window.title = "Bamboo Pictures"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        placeButtons(true)
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 760, height: 480)
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = root
        window.delegate = self
        gallery.host = self
        viewer.host = self
        let panel = NSHostingView(rootView: Panel(library: library, state: state))
        self.panel = panel
        panel.sizingOptions = []
        panel.safeAreaRegions = []
        note.safeAreaRegions = []
        side.addSubview(panel)
        panel.autoresizingMask = [.width, .height]
        side.addSubview(panelStrip)
        [back, black, gallery, topStrip, empty, bar, copyBar, side, edge, viewer, workBar, note].forEach(root.addSubview)
        black.wantsLayer = true
        black.layer?.backgroundColor = .black
        black.alphaValue = 0
        edge.width = { [weak self] in self?.panelWidth ?? 232 }
        edge.change = { [weak self] w in if let self { self.library.setPanelWidth(min(w, self.root.bounds.width - 480)); self.root.needsLayout = true } }
        root.onLayout = { [weak self] in self?.place() }

        state.onAlbumsOpen = { [weak self] in self?.library.hideSection("albums", false) }
        state.addFolder = { [weak self] in self?.addFolder(nil) }
        state.relocate = { [weak self] in self?.relocate($0) }
        state.askDelete = { [weak self] in self?.askDelete($0) }
        state.setGap = { [weak self] in self?.gallery.setGap($0) }
        state.setTileSize = { [weak self] s in if let self { self.gallery.keepingPlace { self.library.setTileSize(s) } } }
        state.setRowSize = { [weak self] s in if let self { self.gallery.keepingPlace { self.library.setRowSize(s) } } }
        state.openSettings = { [weak self] in self?.openSettings(nil) }
        state.onNaming = { [weak self] in self?.viewer.close() }
        library.onMoved = { [thumbs] in thumbs.follow($0) }
        library.onError = { [weak self] text in
            guard let self else { return }
            let a = NSAlert()
            a.messageText = tr("The change could not be saved")
            a.informativeText = text
            a.beginSheetModal(for: self.window)
        }
        state.trashCopies = { [weak self] in self?.askCopies() }
        state.trash = { [weak self] in self?.trash(nil) }
        state.undo = { [weak self] in self?.undoTrash() }
        library.onNews = { [weak self] in self?.tell($0) }
        library.$selection.map(\.count).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.root.needsLayout = true }.store(in: &bag)
        for p in [library.$copySearch, library.$comparing] { p.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.root.needsLayout = true }.store(in: &bag) }
        for p in [library.$shownSpare, library.$copiesRead] { p.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.root.needsLayout = true }.store(in: &bag) }
        library.layoutChanged.sink { [weak self] in self?.root.needsLayout = true }.store(in: &bag)
        library.$work.map { $0 != nil }.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.root.needsLayout = true }.store(in: &bag)
        state.make = { [weak self] in self?.make($0, nil) }
        library.$scanning.receive(on: RunLoop.main).sink { [weak self] _ in self?.root.needsLayout = true }.store(in: &bag)
        state.$note.receive(on: RunLoop.main).sink { [weak self] _ in self?.root.needsLayout = true }.store(in: &bag)
        library.$settings.map(\.slides).removeDuplicates().sink { Motion.on = $0 }.store(in: &bag)
        library.$settings.map(\.glass).removeDuplicates().sink { [weak self] in self?.setGlass($0) }.store(in: &bag)
        library.$settings.map(\.theme).removeDuplicates().sink { NSApp.appearance = $0 == "light" ? NSAppearance(named: .aqua) : $0 == "dark" ? NSAppearance(named: .darkAqua) : nil }.store(in: &bag)
    }

    /// An empty toolbar: with it macOS puts the window buttons where it does in its own apps with a sidebar. On the full
    /// screen it would be a bar above the pictures, so it goes away there.
    private func placeButtons(_ on: Bool) {
        guard on else { window.toolbar = nil; return }
        let t = NSToolbar(identifier: "main")
        t.allowsUserCustomization = false
        t.displayMode = .iconOnly
        window.toolbar = t
        window.toolbarStyle = .unified
    }

    var frosts: [Frost] { [back, side, viewer.side, viewer.editSide, viewer.film] }
    private func setGlass(_ g: Double) { for f in frosts { f.clear = full ? 0 : min(1, max(0, g)) } }
    /// On the full screen nothing is behind the window and glass would only show its own blue grey tint. The window is
    /// solid there, light or dark as the rest, and an open picture lies on black.
    private(set) var full = false {
        didSet {
            placeButtons(!full)
            setGlass(library.settings.glass)
            viewer.film.black = full
            viewer.appearance = full ? NSAppearance(named: .darkAqua) : nil
            black.alphaValue = full && viewer.active ? 1 : 0
            viewer.needsLayout = true
        }
    }
    var onBlack: Bool { full && black.alphaValue == 1 }

    private func place() {
        let w = panelWidth, b = root.bounds
        back.frame = b
        black.frame = b
        side.frame = CGRect(x: panelHidden ? -w : 0, y: 0, width: w, height: b.height)
        panel.frame = side.bounds
        panelStrip.frame = CGRect(x: 0, y: b.height - 48, width: w, height: 48)     // the panel counts from the bottom
        topStrip.frame = CGRect(x: w, y: 0, width: b.width - w, height: max(6, library.margin))
        edge.frame = CGRect(x: w - 3, y: 0, width: 7, height: b.height)
        edge.isHidden = viewer.active || panelHidden
        gallery.frame = CGRect(x: w, y: 0, width: b.width - w, height: b.height)
        viewer.frame = b
        let s = bar.fittingSize, n = note.fittingSize, e = empty.fittingSize, middle = w + (b.width - w) / 2
        bar.isHidden = library.selection.isEmpty || viewer.active
        bar.frame = CGRect(x: (middle - s.width / 2).rounded(), y: b.height - s.height - (library.film ? 122 : 24), width: s.width, height: s.height)
        let c = copyBar.fittingSize
        copyBar.isHidden = !copyBarShown || viewer.active
        copyBar.frame = CGRect(x: (middle - c.width / 2).rounded(), y: b.height - c.height - (library.film ? 122 : 24), width: c.width, height: c.height)
        note.frame = CGRect(x: ((viewer.active ? b.midX : middle) - n.width / 2).rounded(), y: b.height - 90 - viewer.lift - n.height, width: n.width, height: n.height)
        let q = workBar.fittingSize
        workBar.isHidden = library.work.map { $0.total < 2 && $0.kind == "turn" } ?? true
        workBar.frame = CGRect(x: ((viewer.active ? b.midX : middle) - q.width / 2).rounded(), y: 60, width: q.width, height: q.height)
        empty.isHidden = library.count > 0 || !library.cards.isEmpty
        empty.frame = CGRect(x: (middle - e.width / 2).rounded(), y: ((b.height - e.height) / 2).rounded(), width: e.width, height: e.height)
    }

    private var copyBarShown: Bool { library.copiesShown && library.selection.isEmpty && (library.copySearch || library.comparing || library.shownSpare > 0) }

    // MARK: Viewer

    func openPicture(_ index: Int) { viewer.open(index) }
    func tileFrame(_ index: Int) -> CGRect { gallery.convert(gallery.frameOf(index), to: viewer) }
    func viewerChanged(_ index: Int?) {
        gallery.opened = index
        if let index { gallery.setCurrent(index) } else { gallery.takeKeys(); root.needsLayout = true }
    }
    func viewerMoves(open: Bool, duration: Double, timing: CAMediaTimingFunction) {
        panelHidden = open
        edge.isHidden = open
        gallery.busy = open
        bar.isHidden = open || library.selection.isEmpty
        copyBar.isHidden = open || !copyBarShown
        if !open { side.isHidden = false; gallery.isHidden = false }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = duration
            c.timingFunction = timing
            side.animator().setFrameOrigin(CGPoint(x: open ? -panelWidth : 0, y: 0))
            gallery.animator().alphaValue = open ? 0 : 1
            black.animator().alphaValue = open && full ? 1 : 0
        } completionHandler: { MainActor.assumeIsolated { [weak self] in
            guard let self, self.panelHidden == open else { return }
            self.side.isHidden = open       // nothing behind the picture can be reached by keys or VoiceOver
            self.gallery.isHidden = open
        } }
    }
    func viewerControls(shown: Bool) {
        for k in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(k)?.animator().alphaValue = shown ? 1 : 0 }
    }
    func escape() { library.clearSelection() }
    func windowWillEnterFullScreen(_ n: Notification) { full = true }
    func windowDidEnterFullScreen(_ n: Notification) { viewer.needsLayout = true }
    func windowDidFailToEnterFullScreen(_ w: NSWindow) { full = false }
    func windowDidExitFullScreen(_ n: Notification) { full = false }

    // MARK: Trash, copies, pictures from outside

    private var pointed: Pointed { if let i = viewer.index { .one(i) } else { gallery.pointed } }
    func trash(_ index: Int?) { library.trash(index) }
    private func askCopies() {
        let a = NSAlert()
        a.messageText = tr("Move the copies to the Trash?")
        a.informativeText = tr("Copies to remove: %1 (%2)", String(library.shownSpare), library.spareSize) + "\n\n" + tr("One of each picture stays and gets the stars and albums of its copies. Every file is compared once more before it goes.")
        a.addButton(withTitle: tr("Move to Trash"))
        a.addButton(withTitle: tr("Cancel"))
        a.beginSheetModal(for: window) { [weak self] r in if r == .alertFirstButtonReturn { self?.library.trashCopies() } }
    }
    func undoTrash() { library.undo() }
    /// Asks what to make of them.
    func make(_ kind: Making.Kind, _ index: Int?) {
        let all = library.pictures(index).filter(\.readable)
        guard !all.isEmpty, window.attachedSheet == nil else { return }
        let ids = all.map(\.id)
        MakingDialog(kind, all) { [weak self] m in
            guard let l = self?.library else { return }
            // Those that were chosen, whatever happened to the selection meanwhile.
            l.make(m, ids: ids)
        }.show(over: window)
    }
    private func onPointed(_ run: (Int?) -> Void) { switch pointed { case .nothing: break; case .selection: run(nil); case .one(let i): run(i) } }
    @objc func rotateLeft(_ s: Any?) { if viewer.active { viewer.rotate(clockwise: false) } else { onPointed { library.turn($0, clockwise: false) } } }
    @objc func rotateRight(_ s: Any?) { if viewer.active { viewer.rotate(clockwise: true) } else { onPointed { library.turn($0, clockwise: true) } } }
    @objc func editPicture(_ s: Any?) {
        if viewer.active { viewer.edit() } else if let i = library.selection.count == 1 ? library.index(of: library.selection.first!) : { if case .one(let i) = pointed { i } else { nil } }() { viewer.show(i); viewer.edit() }
    }
    @objc func resizePictures(_ s: Any?) { onPointed { make(.resize, $0) } }
    @objc func convertPictures(_ s: Any?) { onPointed { make(.convert, $0) } }
    @objc func exportPictures(_ s: Any?) { onPointed { make(.export, $0) } }
    @objc func moveToTrash(_ s: Any?) { switch pointed { case .nothing: break; case .selection: trash(nil); case .one(let i): trash(i) } }
    func copyPictures() { switch pointed { case .nothing: break; case .selection: copy(nil); case .one(let i): copy(i) } }

    /// The files, and of a single one also the picture itself for apps that take no files.
    func copy(_ index: Int?, to board: NSPasteboard = .general) {
        let all = library.pictures(index)
        guard !all.isEmpty else { return }
        board.clearContents()
        board.writeObjects(all.map { $0.url as NSURL })
        state.say(all.count == 1 ? tr("Copied") : trn("%n pictures copied", all.count))
        guard all.count == 1, let p = all.first, p.readable else { return }
        let mine = board.changeCount
        _ = thumbs.load(p, 8192, large: true) { image in
            guard let image, board.changeCount == mine else { return }
            let item = NSPasteboardItem()
            item.setString(p.url.absoluteString, forType: .fileURL)
            item.setDataProvider(CopiedPicture(image), forTypes: [.png, .tiff])
            board.clearContents()
            board.writeObjects([item])
        }
    }
    private func tell(_ n: Library.News) {
        switch n {
        case .opened(let i): settings.window.close(); viewer.show(i)
        case .trashed(let n, let back): state.say(n == 1 ? tr("Moved to Trash") : trn("%n pictures moved to Trash", n), undo: back)
        case .deleted(let n): state.say(n == 1 ? tr("Deleted") : trn("%n pictures deleted", n))
        case .restored(let i, let n):
            if viewer.active, let i { viewer.show(i) }
            state.say(n == 1 ? tr("Brought back from the Trash") : trn("%n pictures brought back from the Trash", n))
        case .failed(let text): state.say(text)
        case .relocated(let path): state.say(tr("Now in %1", path))
        case .renamed(let name): state.say(tr("Renamed to %1", name))
        case .worked(let kind, let n, let back):
            switch kind {
            case "turn", "edit": if n > 1 { state.say(kind == "turn" ? trn("%n pictures turned", n) : trn("%n pictures changed", n)) }
            default: state.say(back ? (n == 1 ? tr("Replaced. The original is in the Trash.") : trn("%n pictures replaced. The originals are in the Trash.", n)) : n == 1 ? tr("1 picture saved") : trn("%n pictures saved", n), undo: back)
            }
        case .scanned(let name, let n, let readable):
            state.say(!readable ? tr("%1 cannot be read now", name) : n == 0 ? tr("No new pictures in %1", name) : n == 1 ? tr("1 new picture in %1", name) : trn("%n new pictures in %1", n, name))
        case .cannotTrash(let n, let name):
            let a = NSAlert()
            a.messageText = n == 1 ? tr("Delete “%1” permanently?", name) : trn("Delete %n pictures permanently?", n)
            a.informativeText = tr("There is no Trash on that disk. A deleted picture cannot be brought back.")
            a.addButton(withTitle: tr("Cancel"))
            a.addButton(withTitle: tr("Delete Permanently")).hasDestructiveAction = true
            a.beginSheetModal(for: window) { [weak self] r in if r == .alertSecondButtonReturn { self?.library.deleteForever() } }
        }
    }

    // MARK: Menus

    /// The menu of a selected picture works on the whole selection.
    func say(_ text: String) { state.say(text) }
    func menu(for index: Int) -> NSMenu {
        let open = viewer.active, many = !open && library.isSelected(index) && library.selection.count > 1, id = library.picture(index)?.id ?? 0
        // The picture itself and not its place, which a scan may change while the menu is open. nil = the selected ones.
        func on(_ run: @escaping @MainActor (MainWindow, Int?) -> Void) -> @MainActor () -> Void {
            { [weak self] in
                guard let self else { return }
                if many { run(self, nil) } else if let i = self.library.index(of: id) { run(self, i) }
            }
        }
        func one(_ run: @escaping @MainActor (MainWindow, Int) -> Void) -> @MainActor () -> Void { { [weak self] in if let self, let i = self.library.index(of: id) { run(self, i) } } }
        let m = NSMenu()
        func add(_ title: String, _ symbol: String, to: NSMenu? = nil, _ run: @escaping @MainActor () -> Void) { (to ?? m).addItem(ActionItem(title, symbol, run)) }
        if !open { add(tr("Open"), "arrow.up.left.and.arrow.down.right", one { $0.openPicture($1) }) }
        if library.copiesShown {
            add(tr("Keep This One"), "checkmark.circle", one { $0.library.keepCopy($1) })
            add(tr("Keep All Copies"), "checkmark.rectangle.stack", one { $0.library.keepAllCopies($1) })
            m.addItem(.separator())
        }
        if library.scope != "opened" {      // what is not in the library has no stars and albums
        add(tr("Add or Remove Star"), "star", on { $0.library.star($1) })
        let item = NSMenuItem(title: tr("Add to Album"), action: nil, keyEquivalent: ""), albums = NSMenu()
        let targets = library.albumTree.filter { !$0.smart }
        for a in targets {
            add(a.name, "rectangle.stack", to: albums, on { AlbumMenu.add($0.library, $0.state, a.album, $1) })
            albums.items.last!.indentationLevel = a.depth
        }
        if !targets.isEmpty { albums.addItem(.separator()) }
        add(tr("New Album…"), "plus", to: albums, on { AlbumMenu.create($0.library, $0.state, $1) })
        item.submenu = albums
        item.image = NSImage(systemSymbolName: "rectangle.stack.badge.plus", accessibilityDescription: nil)
        m.addItem(item)
        if library.scopeAlbum != 0 { add(tr("Use as Album Cover"), "photo", one { w, i in w.library.setCover(w.library.scopeAlbum, i); w.state.say(tr("This is the cover of %1 now", w.library.albumName(w.library.scopeAlbum))) }) }
        if library.album(library.scopeAlbum)?.rule == nil, library.scopeAlbum != 0 { add(tr("Remove from This Album"), "minus.circle", on { $0.library.removeFromAlbum($0.library.scopeAlbum, $1) }) }
        }
        m.addItem(.separator())
        if !many { add(tr("Edit"), "slider.horizontal.3", one { w, i in if w.viewer.active { w.viewer.edit() } else { w.viewer.show(i); w.viewer.edit() } }) }
        add(tr("Rotate Left"), "rotate.left", on { $0.library.turn($1, clockwise: false) })
        add(tr("Rotate Right"), "rotate.right", on { $0.library.turn($1, clockwise: true) })
        let light = NSMenuItem(title: tr("Light and Colour"), action: nil, keyEquivalent: ""), looks = NSMenu()
        if !many { add(tr("Copy Light and Colour"), "doc.on.doc", to: looks, one { w, i in if let p = w.library.picture(i) { w.library.copiedLook = (try? Edits.read(p.path))??.look ?? .init() } }) }
        if let l = library.copiedLook { add(tr("Paste Light and Colour"), "doc.on.clipboard", to: looks, on { $0.library.setLook(l, $1) }) }
        for l in library.settings.looks { add(l.name, "camera.filters", to: looks, on { $0.library.setLook(l.look, $1) }) }
        light.submenu = looks
        light.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: nil)
        if looks.numberOfItems > 0 { m.addItem(light) }
        if library.pictures(many ? nil : index).contains(where: { $0.edited != 0 }) { add(tr("Revert to Original"), "arrow.uturn.backward", on { $0.library.revert($1) }) }
        add(tr("Resize…"), "arrow.up.left.and.arrow.down.right.square", on { $0.make(.resize, $1) })
        add(tr("Convert…"), "arrow.triangle.2.circlepath", on { $0.make(.convert, $1) })
        add(tr("Export…"), "square.and.arrow.up", on { $0.make(.export, $1) })
        m.addItem(.separator())
        add(tr("Show in Finder"), "folder", one { if let p = $0.library.picture($1) { NSWorkspace.shared.activateFileViewerSelecting([p.url]) } })
        add(tr("Copy"), "doc.on.doc", on { $0.copy($1) })
        add(tr("Copy Path"), "link", one { if let p = $0.library.picture($1) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(p.path, forType: .string) } })
        if open {
            m.addItem(.separator())
            for (size, title, symbol) in [("fit", tr("Fit in the Window"), "arrow.down.right.and.arrow.up.left"), ("fill", tr("Fill the Window"), "arrow.up.left.and.arrow.down.right"), ("actual", tr("Actual Size"), "1.magnifyingglass")] {
                add(title, symbol) { [weak self] in self?.viewer.setSize(size) }
                m.items.last!.state = library.settings.pictureSize == size ? .on : .off
            }
            m.addItem(.separator())
            add(viewer.model.details ? tr("Hide Details") : tr("Show Details"), "info.circle") { [weak self] in self?.viewer.toggleDetails() }
            add(library.settings.viewerFilm ? tr("Hide Film Strip") : tr("Show Film Strip"), "film") { [weak self] in self?.viewer.toggleFilm() }
        }
        m.addItem(.separator())
        add(tr("Move to Trash"), "trash", on { $0.trash($1) })
        return m
    }

    /// Of an album or a folder shown as a tile: the same as in the panel.
    func menu(for c: Card) -> NSMenu {
        let m = NSMenu()
        for i in PlaceMenu.items(c.key, library, state) {
            if let i { m.addItem(ActionItem(i.title, i.symbol, i.run)) } else { m.addItem(.separator()) }
        }
        return m
    }
    func added(_ count: Int, to album: Int) { state.say(count == 1 ? tr("Added to %1", library.albumName(album)) : trn("%n pictures added to %1", count, library.albumName(album))) }

    @objc func addFolder(_ sender: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
        p.message = tr("Choose folders with pictures. The pictures stay where they are.")
        p.prompt = tr("Add")
        p.beginSheetModal(for: settings.window.isKeyWindow ? settings.window : window) { [weak self] r in if r == .OK { p.urls.forEach { self?.library.addFolder($0) } } }
    }
    func relocate(_ path: String) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = tr("Where is “%1” now?", (path as NSString).lastPathComponent)
        p.prompt = tr("Choose")
        p.beginSheetModal(for: window) { [weak self] r in if r == .OK, let u = p.url { self?.library.relocateFolder(path, u) } }
    }
    func askDelete(_ row: TreeRow) {
        let a = NSAlert(), inside = library.albumsInside(row.album)
        a.messageText = tr("Delete the album “%1”?", row.name)
        a.informativeText = (inside > 0 ? tr("Albums inside it go too: %1.", String(inside)) + " " : "") + tr("The pictures stay where they are.")
        a.addButton(withTitle: tr("Delete Album")).hasDestructiveAction = true
        a.addButton(withTitle: tr("Cancel"))
        a.beginSheetModal(for: window) { [weak self] r in if r == .alertFirstButtonReturn { self?.library.deleteAlbum(row.album) } }
    }
    @objc func newAlbum(_ s: Any?) { window.makeKeyAndOrderFront(nil); viewer.close(); state.newAlbum() }
    @objc func find(_ s: Any?) { window.makeKeyAndOrderFront(nil); viewer.close(); state.searchFocus += 1 }
    @objc func openSettings(_ s: Any?) { settings.show(over: window) }
    @objc func setView(_ s: NSMenuItem) { library.setMode(TileLayout.Mode.allCases[s.tag]) }
    @objc func setGroup(_ s: NSMenuItem) { library.setGroup(Grouping.allCases[s.tag]) }
    @objc func setSort(_ s: NSMenuItem) { library.setSort(Sorting.allCases[s.tag]) }
    @objc func setAscending(_ s: NSMenuItem) { library.setAscending(s.tag == 1) }
    @objc func setSubfolders(_ s: NSMenuItem) { library.setSubfolders(!library.settings.subfolders) }
    @objc func larger(_ s: Any?) { scale(1.2) }
    @objc func smaller(_ s: Any?) { scale(1 / 1.2) }
    private func scale(_ f: Double) {
        if viewer.active { viewer.zoom(by: f * f, at: CGPoint(x: viewer.bounds.midX, y: viewer.bounds.midY)) }
        else { gallery.resizeTiles(f, at: CGPoint(x: gallery.bounds.midX, y: gallery.bounds.midY)) }
    }
    @objc func rescan(_ s: Any?) { library.rescan() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(rescan(_:)): i.isHidden = library.settings.autoLook; return !library.scanning
        case #selector(setView(_:)): i.state = TileLayout.Mode.allCases[i.tag] == library.mode ? .on : .off; return !viewer.active && !library.copiesShown
        case #selector(setGroup(_:)): i.state = Grouping.allCases[i.tag] == library.group ? .on : .off; return !viewer.active
        case #selector(setSort(_:)): i.state = Sorting.allCases[i.tag] == library.sorting ? .on : .off; return !viewer.active
        case #selector(setAscending(_:)): i.state = (i.tag == 1) == library.settings.ascending ? .on : .off; return !viewer.active
        case #selector(setSubfolders(_:)): i.state = library.settings.subfolders ? .on : .off; return !viewer.active
        case #selector(rotateLeft(_:)), #selector(rotateRight(_:)), #selector(resizePictures(_:)), #selector(convertPictures(_:)), #selector(exportPictures(_:)): return window.attachedSheet == nil && pointed != .nothing && !(window.firstResponder is NSText) && (viewer.editor == nil || i.action == #selector(rotateLeft(_:)) || i.action == #selector(rotateRight(_:)))
        case #selector(editPicture(_:)): return window.attachedSheet == nil && viewer.editor == nil && (viewer.active || library.selection.count == 1 || library.selection.isEmpty && pointed != .nothing) && !(window.firstResponder is NSText)
        case #selector(moveToTrash(_:)) where viewer.editor != nil: return false
        case #selector(moveToTrash(_:)): return window.attachedSheet == nil && pointed != .nothing && !(window.firstResponder is NSText)
        default: return window.attachedSheet == nil
        }
    }
}

/// Written out only when another app asks for it.
final class CopiedPicture: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    private let image: CGImage
    init(_ i: CGImage) { image = i }
    func pasteboard(_ b: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        let r = NSBitmapImageRep(cgImage: image)
        if let d = r.representation(using: type == .png ? .png : .tiff, properties: [:]) { item.setData(d, forType: type) }
    }
}

final class ActionItem: NSMenuItem {
    private var run: (@MainActor () -> Void)?
    init(_ title: String, _ symbol: String, _ run: @escaping @MainActor () -> Void) {
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        self.run = run
        target = self
    }
    required init(coder: NSCoder) { super.init(coder: coder) }
    @objc private func go() {
        let run = run
        MainActor.assumeIsolated { run?() }
    }
}
