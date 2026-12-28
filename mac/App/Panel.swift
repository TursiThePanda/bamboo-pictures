import AppKit
import SwiftUI

/// What the parts of the window share besides the library.
@MainActor
final class WindowState: ObservableObject {
    struct Naming: Equatable { var parent: Int; var rename = 0; var text = "" }
    @Published var naming: Naming?
    @Published var settingsOpen = false
    @Published var searchFocus = 0
    @Published var note = ""
    @Published var albumsOpen = true
    @Published var foldersOpen = true
    /// A new album may be made for pictures: they go in as soon as it has a name.
    enum Waiting: Equatable { case nothing, selection, picture(id: Int) }
    var waiting = Waiting.nothing
    var addFolder: () -> Void = {}
    var askDelete: (TreeRow) -> Void = { _ in }
    var setGap: (Double) -> Void = { _ in }
    private var fading: Task<Void, Never>?

    func say(_ t: String) {
        note = t
        fading?.cancel()
        fading = Task { [weak self] in try? await Task.sleep(for: .seconds(1.8)); if !Task.isCancelled { self?.note = "" } }
    }
    func newAlbum(in parent: Int = 0, for pictures: Waiting = .nothing) { waiting = pictures; albumsOpen = true; naming = Naming(parent: parent) }
    func endNaming(_ save: Bool, _ library: Library) {
        guard let n = naming else { return }
        naming = nil
        let to = waiting
        waiting = .nothing
        guard save, !n.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if n.rename != 0 { library.renameAlbum(n.rename, n.text); return }
        let id = library.createAlbum(n.text, parent: n.parent)
        guard id != 0 else { return }
        switch to {
        case .nothing: return
        case .selection: library.addToAlbum(id); library.clearSelection()
        case .picture(let p): if let i = library.index(of: p) { library.addToAlbum(id, i) } else { return }
        }
        say("Added to \(library.albumName(id))")
    }
}

/// "Add to Album" with all albums, the inner ones moved in. `target` nil = the selection.
struct AlbumMenu: View {
    @ObservedObject var library: Library
    let target: () -> Int?
    @EnvironmentObject private var state: WindowState
    var body: some View {
        Menu("Add to Album") {
            ForEach(library.albumTree) { a in
                Button(String(repeating: "    ", count: a.depth) + a.name) { AlbumMenu.add(library, state, a.album, target()) }
            }
            if !library.albumTree.isEmpty { Divider() }
            Button("New Album…") { AlbumMenu.create(library, state, target()) }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).font(.system(size: 13, weight: .medium)).fixedSize()
    }
    static func add(_ library: Library, _ state: WindowState, _ album: Int, _ target: Int?) {
        library.addToAlbum(album, target)
        if target == nil { library.clearSelection() }
        state.say("Added to \(library.albumName(album))")
    }
    static func create(_ library: Library, _ state: WindowState, _ target: Int?) {
        state.newAlbum(for: target.flatMap { library.picture($0) }.map { .picture(id: $0.id) } ?? .selection)
        state.onNaming?()
    }
}
extension WindowState { var onNaming: (() -> Void)? { get { namingHook } set { namingHook = newValue } } }
@MainActor private var namingHook: (() -> Void)?

struct Panel: View {
    @ObservedObject var library: Library
    @ObservedObject var state: WindowState
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 9) {
            VStack(spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $library.search).textFieldStyle(.plain).focused($searching)
                        .onExitCommand { library.search = ""; searching = false }
                    if !library.search.isEmpty {
                        Button { library.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help("Clear Search").accessibilityLabel("Clear Search")
                    }
                }
                .padding(.horizontal, 9).frame(height: 30).background(RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.07)))
                Picker("View", selection: Binding(get: { library.mode }, set: { library.setMode($0) })) {
                    Image(systemName: "rectangle.3.group").help("Tiles").accessibilityLabel("Tiles").tag(TileLayout.Mode.tiles)
                    Image(systemName: "square.grid.2x2").help("Squares").accessibilityLabel("Squares").tag(TileLayout.Mode.squares)
                    Image(systemName: "list.bullet").help("List").accessibilityLabel("List").tag(TileLayout.Mode.list)
                    Image(systemName: "film").help("Film Strip").accessibilityLabel("Film Strip").tag(TileLayout.Mode.film)
                }
                .pickerStyle(.segmented).buttonSizing(.flexible).labelsHidden()
                HStack {
                    Text("Group by").foregroundStyle(.secondary)
                    Spacer()
                    Picker("Group by", selection: Binding(get: { library.group }, set: { library.setGroup($0) })) {
                        ForEach(Grouping.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            .padding(.horizontal, 12)
            List(selection: Binding(get: { library.scope }, set: { if let s = $0 { library.scope = s } })) {
                row("All Pictures", "photo.on.rectangle", library.total).tag("all")
                row("Starred", "star", library.starredCount).tag("starred")
                Section(isExpanded: $state.albumsOpen) {
                    ForEach(library.albumRows) { a in
                        if state.naming?.rename == a.album { NameField(state: state, library: library, depth: a.depth) } else {
                            tree(a, "rectangle.stack").contextMenu {
                                Button("New Album Inside…") { state.newAlbum(in: a.album) }
                                Button("Rename…") { state.naming = .init(parent: -1, rename: a.album, text: a.name) }
                                Divider()
                                Button("Delete Album…") { state.askDelete(a) }
                            }
                        }
                        if state.naming?.rename == 0 && state.naming?.parent == a.album { NameField(state: state, library: library, depth: a.depth + 1) }
                    }
                    if state.naming?.rename == 0 && state.naming?.parent == 0 { NameField(state: state, library: library, depth: 0) }
                } header: { header("Albums", "New Album") { state.newAlbum() } }
                Section(isExpanded: $state.foldersOpen) {
                    ForEach(library.folderRows) { f in
                        tree(f, "folder").help(f.path).contextMenu {
                            Button("Look for New Pictures") { library.rescan() }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) }
                            if f.isRoot { Divider(); Button("Remove from Library") { library.removeFolder(f.path) } }
                        }
                    }
                } header: { header("Folders", "Add Folder") { state.addFolder() } }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            VStack(alignment: .leading, spacing: 6) {
                if library.scanning && library.scanned > 0 { Text("Reading pictures: \(library.scanned)").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit() }
                Button { state.settingsOpen.toggle() } label: { Label("Settings", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .popover(isPresented: $state.settingsOpen, arrowEdge: .trailing) { SettingsCard(library: library, state: state) }
            }
            .padding(.horizontal, 18).padding(.bottom, 14)
        }
        .font(.system(size: 13))
        .padding(.top, 44)
        .ignoresSafeArea()
        .onChange(of: state.searchFocus) { searching = true }
    }

    private func row(_ name: String, _ symbol: String, _ count: Int) -> some View {
        Label { Text(verbatim: name).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: symbol) }.badge(count)
    }
    private func tree(_ r: TreeRow, _ symbol: String) -> some View {
        HStack(spacing: 2) {
            Button { library.flip(r.key) } label: { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(r.open ? 90 : 0)).frame(width: 12, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).opacity(r.kids ? 1 : 0).disabled(!r.kids).accessibilityHidden(!r.kids).accessibilityLabel(r.open ? "Close" : "Open")
            row(r.name, symbol, r.count)
        }
        .padding(.leading, Double(r.depth) * 14 - 6).tag(r.key)
    }
    private func header(_ name: String, _ help: String, _ add: @escaping () -> Void) -> some View {
        HStack { Text(name); Spacer(); Button(action: add) { Image(systemName: "plus").frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help(help).accessibilityLabel(help) }
    }
}

struct NameField: View {
    @ObservedObject var state: WindowState
    let library: Library, depth: Int
    @FocusState private var focused: Bool
    var body: some View {
        TextField("Album name", text: Binding(get: { state.naming?.text ?? "" }, set: { state.naming?.text = $0 }))
            .textFieldStyle(.roundedBorder).focused($focused).padding(.leading, Double(depth) * 14 + 8)
            .onSubmit { state.endNaming(true, library) }
            .onExitCommand { state.endNaming(false, library) }
            .onChange(of: focused) { if !focused { state.endNaming(true, library) } }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

struct SettingsCard: View {
    @ObservedObject var library: Library
    let state: WindowState
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Appearance").font(.headline)
            HStack { Text("Gaps between pictures"); Spacer(); Text(library.settings.gap == 0 ? "None, edge to edge" : "\(Int(library.settings.gap)) pt").foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: Binding(get: { library.settings.gap }, set: { state.setGap($0) }), in: 0...24).accessibilityLabel("Gaps between pictures")
            Text("The margin and round corners follow the gap.").font(.callout).foregroundStyle(.secondary)
            Button("Default Sizes") { library.setTileSize(1); state.setGap(6) }.disabled(library.settings.gap == 6 && library.settings.tileSize == 1)
            Picker("Look", selection: Binding(get: { library.settings.theme }, set: { library.setTheme($0) })) {
                Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
        }
        .padding(18).frame(width: 320)
    }
}

struct SelectionBar: View {
    @ObservedObject var library: Library
    var body: some View {
        HStack(spacing: 10) {
            Text("\(library.selection.count) selected").font(.system(size: 13, weight: .semibold)).monospacedDigit().padding(.leading, 12)
            RoundButton(symbol: "star", help: "Add or Remove Star") { library.star() }
            AlbumMenu(library: library, target: { nil })
            if library.scopeAlbum != 0 { Button("Remove from Album") { library.removeFromAlbum(library.scopeAlbum) }.buttonStyle(.plain).font(.system(size: 13, weight: .medium)) }
            RoundButton(symbol: "xmark", help: "Clear Selection") { library.clearSelection() }
        }
        .padding(5).fixedSize()
        .glassEffect(.regular, in: Capsule())
    }
}

struct NoteView: View {
    @ObservedObject var state: WindowState
    @State private var last = ""
    var body: some View {
        Text(verbatim: state.note.isEmpty ? last : state.note).font(.system(size: 13)).padding(.horizontal, 16).frame(height: 36).fixedSize()
            .glassEffect(.regular, in: Capsule()).opacity(state.note.isEmpty ? 0 : 1).animation(.easeOut(duration: 0.15), value: state.note.isEmpty)
            .onChange(of: state.note) { if !state.note.isEmpty { last = state.note } }
    }
}

/// In the middle when there is nothing to show.
struct EmptyNote: View {
    @ObservedObject var library: Library
    let state: WindowState
    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 16, weight: .semibold))
            if !text.isEmpty { Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if library.problem.isEmpty && library.roots.isEmpty { Button("Add Folder…") { state.addFolder() }.buttonStyle(.borderedProminent).controlSize(.large) }
        }
        .font(.system(size: 13)).frame(width: 400)
    }
    private var title: String {
        if !library.problem.isEmpty { return "The library cannot be opened" }
        if library.roots.isEmpty { return "Add a folder with pictures" }
        if library.scanning && library.total == 0 { return "Reading pictures…" }
        return library.search.isEmpty ? "No pictures here" : "Nothing found"
    }
    private var text: String {
        if !library.problem.isEmpty { return library.problem }
        if library.roots.isEmpty { return "Pictures stay where they are. Bamboo Pictures only remembers them." }
        return library.search.isEmpty && library.scopeAlbum != 0 ? "Select pictures and choose Add to Album." : ""
    }
}
