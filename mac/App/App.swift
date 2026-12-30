import AppKit

@main
@MainActor
final class App: NSObject, NSApplicationDelegate {
    private var main: MainWindow!
    private var library: Library!
    private var asked: [URL] = []       // files that come before the window is there

    static func main() {
        let app = NSApplication.shared, d = App()
        app.delegate = d
        withExtendedLifetime(d) { app.run() }
    }

    /// --data <folder> keeps the library somewhere else; other arguments are folders to add.
    func applicationDidFinishLaunching(_ n: Notification) {
        var args = Array(CommandLine.arguments.dropFirst()), data: URL?
        if let i = args.firstIndex(of: "--data"), i + 1 < args.count { data = URL(fileURLWithPath: args[i + 1]); args.removeSubrange(i...i + 1) }
#if TESTING
        var results: String?
        if let i = args.firstIndex(of: "--test"), i + 1 < args.count { results = args[i + 1]; args.removeSubrange(i...i + 1) }
        if results != nil { NSApp.setActivationPolicy(.accessory); Words.forced = "en" }
        // A trial of an update: no window comes to the front.
        let updates = args.contains("--updates")
        if updates { args.removeAll { $0 == "--updates" }; NSApp.setActivationPolicy(.accessory) }
        if let i = args.firstIndex(of: "--language"), i + 1 < args.count { Words.forced = args[i + 1]; args.removeSubrange(i...i + 1) }
#endif
        let reader = DecoderClient(), files = FileManager.default
        let caches = data?.appendingPathComponent("thumbnails") ?? files.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? "bamboo-pictures")
        library = Library(data: data ?? files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Bamboo Pictures"), reader: reader)
        main = MainWindow(library: library, thumbs: Thumbs(folder: caches, reader: reader, room: Thumbs.allowed(library.settings.cache)))
        NSApp.mainMenu = menu()
        asked = args.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) } + asked
#if TESTING
        if results != nil { open(asked) }
#endif
#if TESTING
        if let results { WindowTest(main, reader, results).start(); return }
        if updates { Updates.shared.start(); return }
#endif
        if data == nil { main.window.setFrameAutosaveName("Main") }
        if data != nil || !main.window.setFrameUsingName("Main") { main.window.center() }
        main.window.makeKeyAndOrderFront(nil)
        main.gallery.takeKeys()
        NSApp.activate()
        library.goToStart()
        open(asked)
        main.followDevices()
        if data == nil { Updates.shared.start() }
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v { main.window.makeKeyAndOrderFront(nil) }; return true }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard library?.importing != nil else { return .terminateNow }
        let a = NSAlert()
        a.messageText = tr("An import is running")
        a.informativeText = tr("What was copied so far stays. The rest is only on the card.")
        a.addButton(withTitle: tr("Continue the Import"))
        a.addButton(withTitle: tr("Quit"))
        return a.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
    func applicationWillTerminate(_ n: Notification) { library.stop(); if let main { Removal.finish(library, main.thumbs) } }
    func applicationSupportsSecureRestorableState(_ a: NSApplication) -> Bool { true }
    /// Pictures and folders opened from the Finder or dropped on the icon. At the start they come before the window.
    func application(_ a: NSApplication, open urls: [URL]) {
        if main == nil { asked += urls } else { main.window.makeKeyAndOrderFront(nil); open(urls) }
    }
    /// Of more pictures the first is opened; the others are beside it.
    private func open(_ urls: [URL]) {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        folders.forEach(library.addFolder)
        if let picture = urls.first(where: { !folders.contains($0) }) { library.open(picture) }
    }

    @objc private func showHelp(_ sender: Any?) { HelpWindow.shared.show("README") }
    @objc private func showKeys(_ sender: Any?) { HelpWindow.shared.show("shortcuts") }

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func top(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let i = NSMenuItem(), m = NSMenu(title: title)
            items.forEach(m.addItem)
            i.submenu = m
            bar.addItem(i)
            return m
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, to target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.target = target
            i.tag = tag
            return i
        }
        let line = NSMenuItem.separator, w = main!
        _ = top("Bamboo Pictures", [item(tr("About Bamboo Pictures"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))), item(tr("Check for Updates…"), #selector(Updates.check(_:)), to: Updates.shared), line(), item(tr("Settings…"), #selector(MainWindow.openSettings(_:)), ",", to: w), line(),
                                    item(tr("Hide Bamboo Pictures"), #selector(NSApplication.hide(_:)), "h"), item(tr("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
                                    item(tr("Show All"), #selector(NSApplication.unhideAllApplications(_:))), line(), item(tr("Quit Bamboo Pictures"), #selector(NSApplication.terminate(_:)), "q")])
        _ = top(tr("File"), [item(tr("Add Folder…"), #selector(MainWindow.addFolder(_:)), "o", to: w), item(tr("Import from Folder…"), #selector(MainWindow.importFrom(_:)), "i", [.command, .shift], to: w), item(tr("New Album"), #selector(MainWindow.newAlbum(_:)), "n", to: w), item(tr("Scan for New Pictures"), #selector(MainWindow.rescan(_:)), "r", [.command, .shift], to: w), line(),
                         item(tr("Move to Trash"), #selector(MainWindow.moveToTrash(_:)), "\u{8}", to: w), line(), item(tr("Close"), #selector(NSWindow.performClose(_:)), "w")])
        _ = top(tr("Edit"), [item(tr("Undo"), Selector(("undo:")), "z"), item(tr("Redo"), Selector(("redo:")), "Z"), line(), item(tr("Cut"), #selector(NSText.cut(_:)), "x"), item(tr("Copy"), #selector(NSText.copy(_:)), "c"),
                         item(tr("Paste"), #selector(NSText.paste(_:)), "v"), item(tr("Select All"), #selector(NSResponder.selectAll(_:)), "a"), line(), item(tr("Find"), #selector(MainWindow.find(_:)), "f", to: w)])
        _ = top(tr("Picture"), [item(tr("Edit"), #selector(MainWindow.editPicture(_:)), "e", to: w), line(), item(tr("Rotate Left"), #selector(MainWindow.rotateLeft(_:)), "l", to: w), item(tr("Rotate Right"), #selector(MainWindow.rotateRight(_:)), "r", to: w), line(),
                            item(tr("Resize…"), #selector(MainWindow.resizePictures(_:)), to: w), item(tr("Convert…"), #selector(MainWindow.convertPictures(_:)), to: w), item(tr("Export…"), #selector(MainWindow.exportPictures(_:)), "e", [.command, .shift], to: w)])
        let group = NSMenuItem(title: tr("Group By"), action: nil, keyEquivalent: ""), groups = NSMenu()
        for (i, g) in Grouping.allCases.enumerated() { groups.addItem(item(tr(g.rawValue), #selector(MainWindow.setGroup(_:)), to: w, tag: i)) }
        group.submenu = groups
        let sort = NSMenuItem(title: tr("Sort By"), action: nil, keyEquivalent: ""), sorts = NSMenu()
        for (i, s) in Sorting.allCases.enumerated() { sorts.addItem(item(s.title, #selector(MainWindow.setSort(_:)), to: w, tag: i)) }
        sorts.addItem(line())
        sorts.addItem(item(tr("Ascending"), #selector(MainWindow.setAscending(_:)), to: w, tag: 1))
        sorts.addItem(item(tr("Descending"), #selector(MainWindow.setAscending(_:)), to: w, tag: 0))
        sort.submenu = sorts
        _ = top(tr("View"), zip(["Tiles", "Squares", "List", "Film Strip"].map { tr($0) }, 0...).map { item($0, #selector(MainWindow.setView(_:)), String($1 + 1), to: w, tag: $1) }
                + [line(), sort, group, item(tr("Include Subfolders"), #selector(MainWindow.setSubfolders(_:)), to: w), line(), item(tr("Larger"), #selector(MainWindow.larger(_:)), "+", to: w), item(tr("Smaller"), #selector(MainWindow.smaller(_:)), "-", to: w), line(),
                   item(tr("Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        NSApp.windowsMenu = top(tr("Window"), [item(tr("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"), item(tr("Zoom"), #selector(NSWindow.performZoom(_:)))])
        NSApp.helpMenu = top(tr("Help"), [item(tr("Bamboo Pictures Help"), #selector(showHelp(_:)), "?", to: self), item(tr("Keyboard Shortcuts"), #selector(showKeys(_:)), to: self)])
        return bar
    }
}
