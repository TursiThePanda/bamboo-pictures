import AppKit
import SwiftUI

/// Bamboo Pictures > Settings… (⌘,): a window of its own with icons on top, as in Bamboo Files.
/// Changes show at once in the main window beside it.
@MainActor
final class SettingsWindow {
    let window: NSWindow
    private let tabs = Tabs()
    static let width = 460.0

    init(library: Library, state: WindowState, thumbs: Thumbs) {
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        tabs.tabStyle = .toolbar
        func tab(_ title: String, _ symbol: String, _ view: some View) {
            // The window follows the height of what is in the tab, see Tabs.fit.
            let n = tabs.tabViewItems.count, whole = view.neutral().frame(width: Self.width).fixedSize(horizontal: false, vertical: true)
            tabs.heights.append(NSHostingController(rootView: whole).sizeThatFits(in: CGSize(width: Self.width, height: 10_000)).height)
            let c = NSHostingController(rootView: whole.onGeometryChange(for: Double.self) { $0.size.height } action: { [weak tabs] in tabs?.changed(n, $0) }
                .frame(maxHeight: .infinity, alignment: .top))
            c.sizingOptions = []
            c.title = title
            let i = NSTabViewItem(viewController: c)
            i.label = title
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(i)
        }
        tab(tr("View"), "eye", ViewSettings(library: library, state: state))
        tab(tr("Folders"), "folder", FolderSettings(library: library, state: state))
        tab(tr("Storage"), "internaldrive", StorageSettings(library: library, thumbs: thumbs))
        tab(tr("Updates"), "arrow.triangle.2.circlepath", UpdateSettings())
        window.contentViewController = tabs
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.tabbingMode = .disallowed
        tabs.fit(animated: false)
    }

    func show(over main: NSWindow) {
        if !window.isVisible {
            tabs.fit(animated: false)
            window.layoutIfNeeded()
            let m = main.frame, s = window.frame.size
            window.setFrameOrigin(CGPoint(x: m.midX - s.width / 2, y: m.maxY - 90 - s.height))
        }
        window.makeKeyAndOrderFront(nil)
    }
    func select(_ i: Int) { tabs.selectedTabViewItemIndex = i }
}

/// The window is named after the tab and grows or shrinks to its height, its top edge stays.
private final class Tabs: NSTabViewController {
    var heights: [Double] = []
    func changed(_ i: Int, _ height: Double) {
        guard heights.indices.contains(i), abs(heights[i] - height) > 0.5 else { return }
        heights[i] = height
        if i == selectedTabViewItemIndex { fit(animated: true) }
    }
    func fit(animated: Bool) {
        guard let window = view.window, heights.indices.contains(selectedTabViewItemIndex) else { return }
        let inside = window.contentLayoutRect.height, old = window.frame, height = old.height - inside + heights[selectedTabViewItemIndex]
        let new = CGRect(x: old.minX, y: old.maxY - height, width: SettingsWindow.width, height: height)
        guard animated, window.isVisible, !Motion.none else { window.setFrame(new, display: true); return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = Motion.time(0.25)
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            window.animator().setFrame(new, display: true)
        }
    }
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        view.window?.title = item?.label ?? ""
        // Drawing a tab for the first time takes longer than the animation, which would then be over before it is seen.
        view.window?.displayIfNeeded()
        DispatchQueue.main.async { [weak self] in self?.fit(animated: true) }
    }
    override func viewWillAppear() {
        super.viewWillAppear()
        view.window?.title = tabViewItems[selectedTabViewItemIndex].label
    }
}

private struct ViewSettings: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ObservedObject var library: Library
    let state: WindowState
    /// Those added to the library, and the chosen one when it is inside of them.
    private var folders: [String] {
        let f = library.roots.map { "folder:" + $0 }, s = library.settings.start
        return s.hasPrefix("folder:") && !f.contains(s) ? f + [s] : f
    }
    var body: some View {
        Form {
            Section {
                Picker(tr("Appearance"), selection: Binding(get: { library.settings.theme }, set: { library.setTheme($0) })) {
                    Text(tr("Same as the system")).tag("system")
                    Text(tr("Light")).tag("light")
                    Text(tr("Dark")).tag("dark")
                }
                Picker(tr("Highlight colour"), selection: Binding(get: { HighlightColour(rawValue: library.settings.highlight) ?? .accent }, set: { library.setHighlight($0.rawValue) })) {
                    ForEach(HighlightColour.allCases) { c in Label { Text(c.title) } icon: { Image(nsImage: c.sample) }.tag(c) }
                }
                LanguageSettings()
                LabeledContent(tr("Transparency")) {
                    HStack {
                        Slider(value: Binding(get: { library.settings.glass }, set: { library.setGlass($0) }), in: 0...1).accessibilityLabel(tr("Transparency of the window")).highlighted()
                        Text("\(Int((library.settings.glass * 100).rounded())) %").foregroundStyle(.secondary).monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                }
                .disabled(solid)
                Picker(tr("Show at launch"), selection: Binding(get: { library.settings.start }, set: { library.setStart($0) })) {
                    Text(tr("All Pictures")).tag("all")
                    Text(tr("Last location")).tag("last")
                    Text(tr("Albums")).tag("albums")
                    Text(tr("Starred")).tag("starred")
                    if !library.albumTree.isEmpty { Divider() }
                    ForEach(library.albumTree) { Label(String(repeating: "    ", count: $0.depth) + $0.name, systemImage: $0.smart ? "sparkles.rectangle.stack" : "rectangle.stack").tag($0.key) }
                    if !folders.isEmpty { Divider() }
                    ForEach(folders, id: \.self) { Label((String($0.dropFirst(7)) as NSString).lastPathComponent, systemImage: "folder").tag($0) }
                }
            } footer: {
                if solid { Text(tr("Reduce Transparency is on in the settings of the Mac, so the window is solid.")).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
            Section {
                LabeledContent(tr("Gaps between pictures")) {
                    HStack {
                        Slider(value: Binding(get: { library.settings.gap }, set: { state.setGap($0) }), in: 0...24).accessibilityLabel(tr("Gaps between pictures")).highlighted()
                        Text(library.settings.gap == 0 ? tr("None") : "\(Int(library.settings.gap)) pt").foregroundStyle(.secondary).monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                }
                LabeledContent(tr("Size of tiles")) {
                    HStack {
                        Slider(value: Binding(get: { library.settings.tileSize }, set: { state.setTileSize($0) }), in: 0.4...2.4).accessibilityLabel(tr("Size of tiles")).highlighted()
                        Text("\(Int((library.settings.tileSize * 100).rounded())) %").foregroundStyle(.secondary).monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                }
                LabeledContent(tr("Size of list rows")) {
                    HStack {
                        Slider(value: Binding(get: { library.settings.rowSize }, set: { state.setRowSize($0) }), in: 0.7...5).accessibilityLabel(tr("Size of list rows")).highlighted()
                        Text("\(Int((library.settings.rowSize * 100).rounded())) %").foregroundStyle(.secondary).monospacedDigit().frame(width: 56, alignment: .trailing)
                    }
                }
                Button(tr("Default Sizes")) { state.setTileSize(1); state.setRowSize(1); state.setGap(6) }.disabled(library.settings.gap == 6 && library.settings.tileSize == 1 && library.settings.rowSize == 1)
            } footer: {
                Text(tr("The margin and the round corners follow the gap. Without a gap the pictures go from edge to edge. The size of tiles and rows also changes with a pinch on the trackpad or with ⌃ or ⌘ and the mouse wheel."))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            Section {
                Picker(tr("Size of an open picture"), selection: Binding(get: { library.settings.pictureSize }, set: { library.setPictureSize($0) })) {
                    Text(tr("Fit in the window")).tag("fit")
                    Text(tr("Fill the window")).tag("fill")
                    Text(tr("Actual size")).tag("actual")
                }
                Picker(tr("Scroll wheel on an open picture"), selection: Binding(get: { library.settings.wheel }, set: { library.setWheel($0) })) {
                    Text(tr("Next or previous picture")).tag("step")
                    Text(tr("Zoom")).tag("zoom")
                }
                FilmAppSetting(library: library)
                Toggle(tr("Show a map in the details"), isOn: Binding(get: { library.settings.map }, set: { if $0 { MapConsent.ask(library, in: NSApp.keyWindow) } else { library.setMap(false) } })).highlighted()
                Toggle(tr("Animations"), isOn: Binding(get: { library.settings.slides }, set: { library.setSlides($0) })).highlighted()
            } footer: {
                Text(tr("Fit shows the whole picture and never enlarges it, so a small one stays sharp. Fill enlarges small ones to the window. At actual size a large picture reaches over the edges and is moved by dragging. A pinch on the trackpad, or ⌃ or ⌘ and the mouse wheel, always zooms."))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
    }
}

/// macOS reads the language of an app when it starts, so a change needs a restart.
private struct LanguageSettings: View {
    private static var set: String { (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String])?.first ?? "" }
    @State private var choice = Self.set
    private let before = Self.set
    var body: some View {
        Picker(tr("Language"), selection: $choice) {
            Text(tr("Same as the system")).tag("")
            Divider()
            ForEach(Words.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
        }
        .onChange(of: choice) { _, code in
            if code.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
        }
        if choice != before {
            HStack {
                Text(tr("Bamboo Pictures uses the new language after it restarts.")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(tr("Restart Now")) { Self.restart() }
            }
        }
    }
    private static func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

private struct FolderSettings: View {
    @ObservedObject var library: Library
    let state: WindowState
    var body: some View {
        Form {
            Section {
                if library.roots.isEmpty { Text(tr("No folders yet")).foregroundStyle(.secondary) }
                ForEach(library.roots, id: \.self) { path in
                    LabeledContent {
                        Button(tr("Remove")) { library.removeFolder(path) }.accessibilityLabel(tr("Remove %1", path))
                    } label: {
                        Label { Text(verbatim: (path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(path) } icon: { Image(systemName: "folder") }
                    }
                }
                HStack {
                    Button(tr("Add Folder…")) { state.addFolder() }
                    if !library.settings.autoLook { Button(tr("Scan for New Pictures")) { library.rescan() }.disabled(library.roots.isEmpty || library.scanning) }
                }
            } footer: {
                Text(tr("Pictures stay where they are. A removed folder only leaves the library; its stars and albums come back when you add it again."))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            Section {
                Toggle(tr("Scan for new pictures automatically"), isOn: Binding(get: { library.settings.autoLook }, set: { library.setAutoLook($0) })).highlighted()
            } footer: {
                Text(tr("The folders are watched and also read every five minutes, because network folders do not report what other computers change."))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
            Section {
                Toggle(tr("Show vector images and icons"), isOn: Binding(get: { library.settings.drawings }, set: { library.setDrawings($0) })).highlighted()
            } footer: {
                Text(tr("SVG, ICO and ICNS. Folders with programs and web pages can hold many of them."))
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
        }
        .formStyle(.grouped).scrollDisabled(true)
    }
}
