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
        if results != nil { NSApp.setActivationPolicy(.accessory) }
#endif
        let reader = DecoderClient(), files = FileManager.default
        let caches = data?.appendingPathComponent("thumbnails") ?? files.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? "bamboo-pictures")
        library = Library(data: data ?? files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Bamboo Pictures"), reader: reader)
        main = MainWindow(library: library, thumbs: Thumbs(folder: caches, reader: reader))
        NSApp.mainMenu = menu()
        asked = args.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) } + asked
#if TESTING
        if results != nil { open(asked) }
#endif
#if TESTING
        if let results { WindowTest(main, reader, results).start(); return }
#endif
        if data == nil { main.window.setFrameAutosaveName("Main") }
        if data != nil || !main.window.setFrameUsingName("Main") { main.window.center() }
        main.window.makeKeyAndOrderFront(nil)
        main.gallery.takeKeys()
        NSApp.activate()
        library.goToStart()
        open(asked)
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v { main.window.makeKeyAndOrderFront(nil) }; return true }
    func applicationWillTerminate(_ n: Notification) { library.stop() }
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
        _ = top("Bamboo Pictures", [item("About Bamboo Pictures", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), line(), item("Settings…", #selector(MainWindow.openSettings(_:)), ",", to: w), line(),
                                    item("Hide Bamboo Pictures", #selector(NSApplication.hide(_:)), "h"), item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
                                    item("Show All", #selector(NSApplication.unhideAllApplications(_:))), line(), item("Quit Bamboo Pictures", #selector(NSApplication.terminate(_:)), "q")])
        _ = top("File", [item("Add Folder…", #selector(MainWindow.addFolder(_:)), "o", to: w), item("New Album", #selector(MainWindow.newAlbum(_:)), "n", to: w), item("Look for New Pictures", #selector(MainWindow.rescan(_:)), "r", to: w), line(),
                         item("Move to Trash", #selector(MainWindow.moveToTrash(_:)), "\u{8}", to: w), line(), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        _ = top("Edit", [item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "Z"), line(), item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
                         item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSResponder.selectAll(_:)), "a"), line(), item("Find", #selector(MainWindow.find(_:)), "f", to: w)])
        let group = NSMenuItem(title: "Group By", action: nil, keyEquivalent: ""), groups = NSMenu()
        for (i, g) in Grouping.allCases.enumerated() { groups.addItem(item(g.rawValue.capitalized, #selector(MainWindow.setGroup(_:)), to: w, tag: i)) }
        group.submenu = groups
        let sort = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: ""), sorts = NSMenu()
        for (i, s) in Sorting.allCases.enumerated() { sorts.addItem(item(s.title, #selector(MainWindow.setSort(_:)), to: w, tag: i)) }
        sorts.addItem(line())
        sorts.addItem(item("Ascending", #selector(MainWindow.setAscending(_:)), to: w, tag: 1))
        sorts.addItem(item("Descending", #selector(MainWindow.setAscending(_:)), to: w, tag: 0))
        sort.submenu = sorts
        _ = top("View", zip(["Tiles", "Squares", "List", "Film Strip"], 0...).map { item($0, #selector(MainWindow.setView(_:)), String($1 + 1), to: w, tag: $1) }
                + [line(), sort, group, item("Include Subfolders", #selector(MainWindow.setSubfolders(_:)), to: w), line(), item("Larger", #selector(MainWindow.larger(_:)), "+", to: w), item("Smaller", #selector(MainWindow.smaller(_:)), "-", to: w), line(),
                   item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        NSApp.windowsMenu = top("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        return bar
    }
}
