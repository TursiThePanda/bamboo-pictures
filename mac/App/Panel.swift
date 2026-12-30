import AppKit
import SwiftUI

/// What the parts of the window share besides the library.
@MainActor
final class WindowState: ObservableObject {
    struct Naming: Equatable { var parent: Int; var rename = 0; var text = ""; var rule: Rule?; var folder = "" }
    @Published var naming: Naming?
    @Published var searchFocus = 0
    @Published var filtering = false
    @Published var editing = 0          // the smart album whose rule is in the search field
    @Published var note = ""
    @Published var noteUndo = false     // the note offers to take it back
    @Published var albumsOpen = true { didSet { if albumsOpen { onAlbumsOpen?() } } }
    var onAlbumsOpen: (() -> Void)?     // hidden albums come back when something wants to show them
    @Published var hiddenOpen = false
    @Published var foldersOpen = true
    /// A new album may be made for pictures: they go in as soon as it has a name.
    enum Waiting: Equatable { case nothing, selection, picture(id: Int) }
    var waiting = Waiting.nothing
    var addFolder: () -> Void = {}
    var relocate: (String) -> Void = { _ in }
    var askDelete: (TreeRow) -> Void = { _ in }
    var setGap: (Double) -> Void = { _ in }
    var setTileSize: (Double) -> Void = { _ in }
    var setRowSize: (Double) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var trash: () -> Void = {}
    var eject: (String) -> Void = { _ in }
    var importChosen: () -> Void = {}
    var make: (Making.Kind) -> Void = { _ in }
    var trashCopies: () -> Void = {}
    var undo: () -> Void = {}
    private var fading: Task<Void, Never>?

    func say(_ t: String, undo: Bool = false) {
        note = t
        noteUndo = undo
        fading?.cancel()
        fading = Task { [weak self] in try? await Task.sleep(for: .seconds(undo ? 6 : 1.8)); if !Task.isCancelled { self?.note = "" } }
    }
    func newAlbum(in parent: Int = 0, for pictures: Waiting = .nothing) { waiting = pictures; albumsOpen = true; naming = Naming(parent: parent) }
    /// The search becomes an album, or the new rule of the one that is changed.
    func saveSearch(_ library: Library) {
        filtering = false
        if editing != 0, library.album(editing) != nil {
            library.setRule(editing, library.currentRule)
            library.show("album:\(editing)")
            editing = 0
        } else {
            editing = 0
            waiting = .nothing
            albumsOpen = true
            naming = Naming(parent: 0, rule: library.currentRule)
        }
    }
    func editRule(_ album: Int, _ library: Library) {
        guard let rule = library.album(album)?.rule else { return }
        library.scope = rule.within
        library.search = rule.search
        library.filter = rule.filter
        editing = album
        filtering = true
    }
    func endNaming(_ save: Bool, _ library: Library) {
        guard let n = naming else { return }
        naming = nil
        let to = waiting
        waiting = .nothing
        guard save, !n.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if !n.folder.isEmpty { library.renameFolder(n.folder, n.text); return }
        if n.rename != 0 { library.renameAlbum(n.rename, n.text); return }
        if let rule = n.rule {
            let id = library.createSmartAlbum(n.text, rule)
            if id != 0 { library.show("album:\(id)") }
            return
        }
        let id = library.createAlbum(n.text, parent: n.parent)
        guard id != 0 else { return }
        switch to {
        case .nothing: return
        case .selection: library.addToAlbum(id); library.clearSelection()
        case .picture(let p): if let i = library.index(of: p) { library.addToAlbum(id, i) } else { return }
        }
        say(tr("Added to %1", library.albumName(id)))
    }
}

/// What can be done with an album or a folder, for the panel and for the tiles. nil = a line between.
@MainActor
enum PlaceMenu {
    struct Item { let title: String, symbol: String; let run: @MainActor () -> Void }
    static func items(_ key: String, _ library: Library, _ state: WindowState) -> [Item?] {
        let star = Item(title: library.isStarred(key) ? tr("Remove Star") : tr("Add Star"), symbol: library.isStarred(key) ? "star.slash" : "star") { library.starPlace(key) }
        let start = library.settings.start == key ? Item(title: tr("Do Not Show at Launch"), symbol: "house") { library.setStart("all") } : Item(title: tr("Show at Launch"), symbol: "house") { library.setStart(key) }
        let hide = library.hides(key) ? Item(title: tr("Show Again"), symbol: "eye") { library.hideSection(key, false) } : Item(title: tr("Hide"), symbol: "eye.slash") { library.hideSection(key, true); state.hiddenOpen = true }
        if key.hasPrefix("folder:") {
            let path = String(key.dropFirst(7))
            let rename = Item(title: tr("Rename…"), symbol: "pencil") {
                library.hideSection("folders", false); state.foldersOpen = true; library.unfoldFolder(path)
                state.naming = .init(parent: -1, rename: -1, text: (path as NSString).lastPathComponent, folder: path)
            }
            var out: [Item?] = [rename, nil, star, start, hide, nil]
            out.append(Item(title: tr("Scan Folder"), symbol: "arrow.clockwise") { library.scanFolder(path) })
            out.append(Item(title: tr("Find Duplicates"), symbol: "square.on.square") { library.findCopies(path) })
            out.append(Item(title: tr("Show in Finder"), symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) })
            if library.roots.contains(path) { out += [nil, Item(title: tr("Change Location…"), symbol: "externaldrive") { state.relocate(path) }, Item(title: tr("Remove from Library"), symbol: "minus.circle") { library.removeFolder(path) }] }
            return out
        }
        guard let id = Int(key.dropFirst(6)), let a = library.album(id) else { return [] }
        let first = a.rule == nil ? Item(title: tr("New Album Inside…"), symbol: "rectangle.stack.badge.plus") { library.unfold(id); state.newAlbum(in: id) } : Item(title: tr("Change Search…"), symbol: "magnifyingglass") { state.editRule(id, library) }
        var out: [Item?] = [first, Item(title: tr("Rename…"), symbol: "pencil") { state.albumsOpen = true; library.unfold(id); state.naming = .init(parent: -1, rename: id, text: a.name) }, nil, star, start, hide]
        if a.cover != 0 { out.append(Item(title: tr("Choose Cover Automatically"), symbol: "photo") { library.setCover(id, nil) }) }
        out += [nil, Item(title: tr("Delete Album…"), symbol: "trash") { if let r = library.albumTree.first(where: { $0.album == id }) { state.askDelete(r) } }]
        return out
    }
}
struct PlaceItems: View {
    let key: String, library: Library, state: WindowState
    var body: some View {
        ForEach(Array(PlaceMenu.items(key, library, state).enumerated()), id: \.offset) { _, i in
            if let i { Button { i.run() } label: { Label(i.title, systemImage: i.symbol).labelStyle(.titleAndIcon) } } else { Divider() }
        }
    }
}

/// "Add to Album" with all albums, the inner ones moved in. `target` nil = the selection.
struct AlbumMenu: View {
    @ObservedObject var library: Library
    let target: () -> Int?
    var small = false       // only the picture of an album, without words
    @EnvironmentObject private var state: WindowState
    var body: some View {
        Menu {
            let targets = library.albumTree.filter { !$0.smart }     // a smart album fills itself
            ForEach(targets) { a in
                Button(String(repeating: "    ", count: a.depth) + a.name) { AlbumMenu.add(library, state, a.album, target()) }
            }
            if !targets.isEmpty { Divider() }
            Button(tr("New Album…")) { AlbumMenu.create(library, state, target()) }
        } label: {
            if small { Image(systemName: "rectangle.stack.badge.plus").font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36).contentShape(Circle()) } else { Text(tr("Add to Album")) }
        }
        .help(small ? tr("Add to Album") : "").accessibilityLabel(tr("Add to Album"))
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).font(.system(size: 13, weight: .medium)).fixedSize()
    }
    static func add(_ library: Library, _ state: WindowState, _ album: Int, _ target: Int?) {
        library.addToAlbum(album, target)
        if target == nil { library.clearSelection() }
        state.say(tr("Added to %1", library.albumName(album)))
    }
    static func create(_ library: Library, _ state: WindowState, _ target: Int?) {
        state.newAlbum(for: target.flatMap { library.picture($0) }.map { .picture(id: $0.id) } ?? .selection)
        state.onNaming?()
    }
}
extension WindowState { var onNaming: (() -> Void)? { get { namingHook } set { namingHook = newValue } } }
@MainActor private var namingHook: (() -> Void)?

/// How the pictures are put in order.
struct OrderMenu: View {
    @ObservedObject var library: Library
    var body: some View {
        Menu {
            Picker(tr("Sort By"), selection: Binding(get: { library.inOwnOrder ? nil : library.sorting }, set: { if let s = $0 { library.setSort(s) } else { library.setOwnOrder(true) } })) {
                if library.scopeAlbum != 0 { Text(tr("Custom Order")).tag(Sorting?.none) }
                ForEach(Sorting.allCases, id: \.self) { Text($0.title).tag(Sorting?.some($0)) }
            }
            .pickerStyle(.inline)
            Picker(tr("Order"), selection: Binding(get: { library.settings.ascending }, set: { library.setAscending($0) })) {
                Text(tr("Ascending")).tag(true)
                Text(tr("Descending")).tag(false)
            }
            .pickerStyle(.inline).labelsHidden().disabled(library.inOwnOrder)
            Divider()
            Picker(tr("Group By"), selection: Binding(get: { library.group }, set: { library.setGroup($0) })) {
                ForEach(Grouping.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
            }
            .pickerStyle(.menu).disabled(library.inOwnOrder)
            Divider()
            Toggle(tr("Include Subfolders"), isOn: Binding(get: { library.settings.subfolders }, set: { library.setSubfolders($0) }))
        } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 28, height: 24).contentShape(Rectangle()) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .background(RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.07)))
        .help(tr("Sort and Group")).accessibilityLabel(tr("Sort and Group"))
    }
}

/// Narrows what is shown. Works as it is typed.
struct FilterForm: View {
    @ObservedObject var library: Library
    @ObservedObject var state: WindowState
    @State private var kinds: [String] = []
    @State private var cameras: [String] = []
    private static let box = 84.0

    var body: some View {
        let wrong = library.limits.wrong
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 9) {
            range(tr("Taken"), $library.filter.from, $library.filter.to, "", wrong.contains("from"), wrong.contains("to"))
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Text(tr("2024, 2024-07 or 2024-07-15")).font(.system(size: 11)).foregroundStyle(wrong.contains("from") || wrong.contains("to") ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .frame(width: 2 * Self.box + 20, alignment: .leading).frame(maxWidth: .infinity, alignment: .trailing)
            }
            range(tr("File size"), $library.filter.minSize, $library.filter.maxSize, tr("MB"), wrong.contains("minSize"), wrong.contains("maxSize"))
            range(tr("Resolution"), $library.filter.minMp, $library.filter.maxMp, tr("MP"), wrong.contains("minMp"), wrong.contains("maxMp"))
            pick(tr("Kind"), $library.filter.kind, kinds) { $0 == "video" ? tr("Videos") : $0.uppercased() }
            pick(tr("Camera"), $library.filter.camera, cameras) { $0 }
            pick(tr("Orientation"), $library.filter.shape, ["landscape", "portrait", "square"]) { tr($0.capitalized) }
            GridRow {
                Text(tr("Starred only")).foregroundStyle(.secondary)
                Toggle(tr("Starred only"), isOn: $library.filter.starred).highlighted().toggleStyle(.switch).controlSize(.mini).labelsHidden().frame(maxWidth: .infinity, alignment: .trailing)
            }
            Divider()
            HStack {
                Text(library.amount(library.count)).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button(tr("Clear Filters")) { library.filter = Filter() }.disabled(library.filter == Filter())
            }
            .gridCellColumns(2)
            VStack(alignment: .leading, spacing: 5) {
                Button { state.saveSearch(library) } label: { Text(state.editing != 0 ? tr("Save in “%1”", library.albumName(state.editing)) : tr("Save as Smart Album…")).lineLimit(1).frame(maxWidth: .infinity) }
                    .disabled(!library.canSaveRule)
                Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .gridCellColumns(2)
        }
        .font(.system(size: 13)).padding(16).frame(width: 370).presentationBackground(.thickMaterial)
        .onAppear { kinds = (library.hasVideos ? ["video"] : []) + library.present(\.kind); cameras = library.present(\.camera) }
    }
    private var hint: String {
        let place = library.currentRule.within
        let name = place == "all" ? "" : place == "starred" ? tr("Starred") : library.scopeAlbum != 0 ? library.albumName(library.scopeAlbum) : (String(place.dropFirst(7)) as NSString).lastPathComponent
        return name.isEmpty ? tr("The album fills itself with what fits these filters and the searched words.") : tr("The album fills itself with what fits these filters and the searched words, only from “%1”.", name)
    }
    private func range(_ name: String, _ low: Binding<String>, _ high: Binding<String>, _ unit: String, _ lowWrong: Bool, _ highWrong: Bool) -> some View {
        GridRow {
            HStack(alignment: .firstTextBaseline, spacing: 4) { Text(name); if !unit.isEmpty { Text("(\(unit))").font(.system(size: 11)) } }.foregroundStyle(.secondary)
            HStack(spacing: 6) {
                field(tr("from"), name + " " + tr("from"), low, lowWrong)
                Text("–").foregroundStyle(.secondary).frame(width: 8)
                field(tr("to"), name + " " + tr("to"), high, highWrong)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    private func field(_ hint: String, _ label: String, _ text: Binding<String>, _ wrong: Bool) -> some View {
        TextField(hint, text: text).textFieldStyle(.roundedBorder).frame(width: Self.box).overlay { if wrong { RoundedRectangle(cornerRadius: 6).strokeBorder(.red, lineWidth: 1.5) } }.accessibilityLabel(label)
    }
    private func pick(_ name: String, _ value: Binding<String>, _ all: [String], _ show: @escaping (String) -> String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary)
            Picker(name, selection: value) {
                Text(tr("Any")).tag("")
                Divider()
                ForEach(all, id: \.self) { Text(verbatim: show($0)).tag($0) }
            }
            .buttonSizing(.flexible).labelsHidden().frame(width: 2 * Self.box + 20)     // as wide as two fields and the dash
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct Panel: View {
    @ObservedObject var library: Library
    @ObservedObject var state: WindowState
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 9) {
            VStack(spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Search"), text: $library.search).textFieldStyle(.plain).focused($searching)
                        .onExitCommand { library.search = ""; searching = false }
                    if !library.search.isEmpty {
                        Button { library.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help(tr("Clear Search")).accessibilityLabel(tr("Clear Search"))
                    }
                    Button { state.filtering.toggle() } label: {
                        Image(systemName: library.limits.active > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .foregroundStyle(library.limits.active > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(tr("Filters")).accessibilityLabel(tr("Filters"))
                    .popover(isPresented: $state.filtering, arrowEdge: .bottom) { FilterForm(library: library, state: state).neutral() }
                }
                .padding(.horizontal, 9).frame(height: 30).background(RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.07)))
                // A filter that was forgotten would look like lost pictures.
                if library.limits.active > 0 {
                    HStack {
                        Text(trn("%n filters are on", library.limits.active)).font(.system(size: 12))
                        Spacer()
                        Button { library.filter = Filter(); state.editing = 0 } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help(tr("Clear Filters")).accessibilityLabel(tr("Clear Filters"))
                    }
                    .padding(.horizontal, 9)
                }
                HStack(spacing: 6) {
                    Picker(tr("View"), selection: Binding(get: { library.mode }, set: { library.setMode($0) })) {
                        Image(systemName: "rectangle.3.group").help(tr("Tiles")).accessibilityLabel(tr("Tiles")).tag(TileLayout.Mode.tiles)
                        Image(systemName: "square.grid.2x2").help(tr("Squares")).accessibilityLabel(tr("Squares")).tag(TileLayout.Mode.squares)
                        Image(systemName: "list.bullet").help(tr("List")).accessibilityLabel(tr("List")).tag(TileLayout.Mode.list)
                        Image(systemName: "film").help(tr("Film Strip")).accessibilityLabel(tr("Film Strip")).tag(TileLayout.Mode.film)
                    }
                    .pickerStyle(.segmented).buttonSizing(.flexible).labelsHidden().disabled(library.copiesShown)
                    OrderMenu(library: library)
                }
            }
            .padding(.horizontal, 12)
            List(selection: Binding(get: { library.copiesShown ? "duplicates" : library.scope }, set: { if let s = $0 { if s == "duplicates" { library.findCopies() } else if s.hasPrefix("device:") { let p = String(s.dropFirst(7)); library.openCard(p, name: library.devices.first { $0.path == p }?.name ?? library.card?.name ?? "") } else { library.scope = s } } })) {
                row(tr("All Pictures"), "photo.on.rectangle", library.total).tag("all")
                row(tr("Starred"), "star", library.starredCount).tag("starred")
                row(library.copiesFolder.isEmpty ? tr("Duplicates") : tr("Duplicates in %1", (library.copiesFolder as NSString).lastPathComponent), "square.on.square", library.spare).tag("duplicates")
                if !library.guest.isEmpty {
                    HStack(spacing: 6) {
                        row(FileManager.default.displayName(atPath: library.guest), "folder", library.guestCount)
                        Button { library.keepGuest() } label: { Image(systemName: "plus").frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help(tr("Add This Folder to the Library")).accessibilityLabel(tr("Add This Folder to the Library"))
                    }
                    .help(library.guest).tag("opened")
                }
                if !library.devices.isEmpty || library.card != nil {
                    Section(tr("Devices")) {
                        ForEach(library.devices, id: \.path) { d in
                            place(d.name, "sdcard", d.path, tr("Eject"), "eject") { state.eject(d.path) }
                        }
                        if let c = library.card, !library.devices.contains(where: { $0.path == c.path }) { place(c.name, "folder", c.path, tr("Close"), "xmark") { library.closeCard(c.path) } }
                    }
                }
                if !library.hides("albums") {
                Section {
                    if state.albumsOpen {
                    ForEach(library.albumRows) { a in
                        if state.naming?.rename == a.album { NameField(state: state, library: library, depth: a.depth) } else {
                            tree(a, a.smart ? "sparkles.rectangle.stack" : "rectangle.stack").contextMenu { PlaceItems(key: a.key, library: library, state: state) }
                                .onDrop(of: [.fileURL], isTargeted: nil) { _ in
                                    let ids = PictureDrag.shared.ids
                                    guard !a.smart, !ids.isEmpty else { return false }
                                    library.addToAlbum(a.album, ids: ids)
                                    state.say(ids.count == 1 ? tr("Added to %1", a.name) : trn("%n pictures added to %1", ids.count, a.name))
                                    return true
                                }
                        }
                        if state.naming?.rename == 0 && state.naming?.parent == a.album { NameField(state: state, library: library, depth: a.depth + 1) }
                    }
                    if state.naming?.rename == 0 && state.naming?.parent == 0 { NameField(state: state, library: library, depth: 0) }
                    }
                } header: { header(tr("Albums"), tr("New Album"), $state.albumsOpen, "albums", go: "albums") { state.newAlbum() } }
                }
                if !library.hides("folders") {
                Section {
                    if state.foldersOpen {
                    ForEach(library.folderRows) { f in
                        if state.naming?.folder == f.path { NameField(state: state, library: library, depth: f.depth) } else {
                            tree(f, "folder").help(f.path).contextMenu { PlaceItems(key: f.key, library: library, state: state) }
                        }
                    }
                    }
                } header: { header(tr("Folders"), tr("Add Folder"), $state.foldersOpen, "folders") { state.addFolder() } }
                }
                // What was put away, and the way back
                if !library.hiddenRows.isEmpty {
                    Section {
                        if state.hiddenOpen {
                            ForEach(library.hiddenRows, id: \.key) { s in
                                Button { withAnimation(Motion.quick) { library.hideSection(s.key, false) } } label: {
                                    HStack { Label { Text(verbatim: s.name).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: s.smart ? "sparkles.rectangle.stack" : s.key.hasPrefix("album") ? "rectangle.stack" : "folder") }; Spacer(); Image(systemName: "eye").foregroundStyle(.secondary).frame(width: 18) }.contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help(tr("Show Again"))
                            }
                        }
                    } header: {
                        Button { withAnimation(Motion.quick) { state.hiddenOpen.toggle() } } label: {
                            HStack { Text(tr("Hidden")); Spacer(); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(state.hiddenOpen ? 90 : 0)).frame(width: 18, height: 18) }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityValue(state.hiddenOpen ? tr("Expanded") : tr("Collapsed")).foregroundStyle(.secondary).frame(height: 26).padding(.trailing, 8)
                    }
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            VStack(alignment: .leading, spacing: 6) {
                if library.scanning && library.readingNew { Text(library.scanned > 0 ? tr("Reading pictures: %1", String(library.scanned)) : tr("Reading pictures…")).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit() }
                Button { state.openSettings() } label: { Label(tr("Settings"), systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 18).padding(.bottom, 14)
        }
        .font(.system(size: 13))
        .padding(.top, 52)
        .ignoresSafeArea()
        .onChange(of: state.searchFocus) { searching = true }
    }

    private func row(_ name: String, _ symbol: String, _ count: Int) -> some View {
        Label { Text(verbatim: name).lineLimit(1).truncationMode(.middle) } icon: { RowIcon(symbol: symbol) }.badge(count)
    }
    /// The number is the one of new files, known once the card was opened.
    private func place(_ name: String, _ symbol: String, _ path: String, _ help: String, _ button: String, _ run: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            row(name, symbol, library.card?.path == path ? library.card!.fresh : 0)
            Button(action: run) { Image(systemName: button).font(.system(size: 11)).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help(help).accessibilityLabel(help)
        }
        .help(path).tag("device:" + path)
    }
    private func tree(_ r: TreeRow, _ symbol: String) -> some View {
        HStack(spacing: 2) {
            Button { library.flip(r.key) } label: { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(r.open ? 90 : 0)).frame(width: 12, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).opacity(r.kids ? 1 : 0).disabled(!r.kids).accessibilityHidden(!r.kids).accessibilityLabel(r.open ? tr("Close") : tr("Open"))
            row(r.name, symbol, r.count)
        }
        .padding(.leading, Double(r.depth) * 14).tag(r.key)
    }
    /// The arrow is always there. The one of the system shows only under the pointer and pushes the plus aside.
    /// With `go` the name shows that place and only the arrow folds.
    private func header(_ name: String, _ help: String, _ open: Binding<Bool>, _ section: String, go: String? = nil, _ add: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            if let go {
                Button { library.scope = go } label: { HStack { Text(name); Spacer() }.frame(height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(tr("Show All Albums")).accessibilityLabel(tr("Show All Albums")).accessibilityAddTraits(library.scope == go ? .isSelected : [])
            }
            Button { withAnimation(Motion.quick) { open.wrappedValue.toggle() } } label: {
                HStack { if go == nil { Text(name); Spacer() }; Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open.wrappedValue ? 90 : 0)).frame(width: 18, height: 18) }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(name).accessibilityValue(open.wrappedValue ? tr("Expanded") : tr("Collapsed"))
            Button { withAnimation(Motion.quick) { library.hideSection(section, true); state.hiddenOpen = true } } label: { Image(systemName: "eye.slash").font(.system(size: 10.5)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(tr("Hide")).accessibilityLabel(tr("Hide")).accessibilityHint(name)
            Button { open.wrappedValue = true; add() } label: { Image(systemName: "plus").frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help(help).accessibilityLabel(help)
        }
        .foregroundStyle(go != nil && library.scope == go ? .primary : .secondary)
        .frame(height: 26)
        .padding(.trailing, 8)      // the plus stands above the numbers of the rows
        .background { if go != nil && library.scope == go { RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.1)).padding(.leading, -4).padding(.trailing, 8) } }
    }
}

/// In the colour of the highlight, but not on a selected row, which has that colour itself.
private struct RowIcon: View {
    let symbol: String
    @Environment(\.backgroundProminence) private var prominence
    var body: some View { Image(systemName: symbol).foregroundStyle(prominence == .increased ? AnyShapeStyle(.white) : AnyShapeStyle(.tint)) }
}

struct NameField: View {
    @ObservedObject var state: WindowState
    let library: Library, depth: Int
    @FocusState private var focused: Bool
    var body: some View {
        TextField(state.naming?.folder.isEmpty == false ? tr("Name") : tr("Album name"), text: Binding(get: { state.naming?.text ?? "" }, set: { state.naming?.text = $0 }))
            .textFieldStyle(.roundedBorder).focused($focused).padding(.leading, Double(depth) * 14 + 14)
            .onSubmit { state.endNaming(true, library) }
            .onExitCommand { state.endNaming(false, library) }
            // A folder on the disk only with Enter
            .onChange(of: focused) { if !focused { state.endNaming(state.naming?.folder.isEmpty ?? true, library) } }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

struct SelectionBar: View {
    @ObservedObject var library: Library
    @EnvironmentObject private var state: WindowState
    private func word(_ t: String, _ run: @escaping () -> Void) -> some View { Button(t, action: run).buttonStyle(.plain).font(.system(size: 13, weight: .medium)).padding(.horizontal, 4) }
    var body: some View { if library.cardShown { card } else { usual } }
    private var card: some View {
        HStack(spacing: 12) {
            Text(library.card?.looking == true ? tr("Reading pictures…") : tr("%1 selected", String(library.selection.count))).font(.system(size: 13, weight: .semibold)).monospacedDigit().padding(.leading, 13)
            word(tr("Select New")) { library.selectNew() }
            if !library.selection.isEmpty { word(tr("Clear Selection")) { library.clearSelection() } }
            Button(tr("Import…")) { state.importChosen() }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                .disabled(library.card?.looking != false || library.importing != nil || library.selection.isEmpty)
        }
        .padding(5).fixedSize()
        .glassEffect(.regular, in: Capsule())
    }
    private var usual: some View {
        HStack(spacing: 10) {
            Text(tr("%1 selected", String(library.selection.count))).font(.system(size: 13, weight: .semibold)).monospacedDigit().padding(.leading, 12)
            if library.scope != "opened" {
                RoundButton(symbol: "star", help: tr("Add or Remove Star")) { library.star() }
                AlbumMenu(library: library, target: { nil })
            }
            if library.scopeAlbum != 0, library.album(library.scopeAlbum)?.rule == nil { Button(tr("Remove from Album")) { library.removeFromAlbum(library.scopeAlbum) }.buttonStyle(.plain).font(.system(size: 13, weight: .medium)) }
            RoundButton(symbol: "rotate.left", help: tr("Rotate Left")) { library.turn(clockwise: false) }
            RoundButton(symbol: "rotate.right", help: tr("Rotate Right")) { library.turn(clockwise: true) }
            word(tr("Resize…")) { state.make(.resize) }
            word(tr("Convert…")) { state.make(.convert) }
            RoundButton(symbol: "trash", help: tr("Move to Trash")) { state.trash() }
            RoundButton(symbol: "xmark", help: tr("Clear Selection")) { library.clearSelection() }
        }
        .padding(5).fixedSize()
        .glassEffect(.regular, in: Capsule())
    }
}

/// What can be done with all copies at once, and how far the search for them is.
struct CopyBar: View {
    @ObservedObject var library: Library
    @EnvironmentObject private var state: WindowState
    var body: some View {
        HStack(spacing: 14) {
            Text(library.comparing ? tr("Comparing the copies…") : library.copySearch ? tr("Looking for copies: %1 of %2", String(library.copiesRead), String(library.copiesToRead)) : tr("Copies to remove: %1 (%2)", String(library.shownSpare), library.spareSize))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
            if !library.comparing && !library.copySearch { Button(tr("Move Copies to Trash…")) { state.trashCopies() }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large) }
        }
        .padding(.leading, 18).padding(.trailing, library.comparing || library.copySearch ? 18 : 7).frame(height: 44).fixedSize()
        .glassEffect(.regular, in: Capsule())
    }
}

/// Above the pictures of a folder: copies in it that an earlier search found. Beside the first title, or in a line of its own.
struct CopyLine: View {
    struct Look: Equatable { var count: Int, deep: Bool, beside: Bool, short: Bool }
    let library: Library, look: Look
    var body: some View {
        HStack(spacing: 8) {
            Text(look.short ? tr("Duplicates") + ": \(look.count)" : look.deep ? tr("There are duplicates in this folder and its subfolders: %1", String(look.count)) : tr("There are duplicates in this folder: %1", String(look.count))).lineLimit(1).foregroundStyle(look.beside ? .secondary : .primary)
            if !look.beside { Spacer(minLength: 8) }
            Button(tr("Show")) { library.findCopies(String(library.scope.dropFirst(7))) }.neutral()
            Button(look.deep ? tr("Hide Here and in Subfolders") : tr("Hide for This Folder")) { library.hideCopies() }.neutral()
        }
        .font(.system(size: 13)).controlSize(look.beside ? .small : .regular)
        .padding(.leading, look.beside ? 0 : 14).padding(.trailing, look.beside ? 0 : 7).frame(maxWidth: look.beside ? nil : .infinity).frame(height: look.beside ? 24 : 38)
        .background(.primary.opacity(look.beside ? 0 : 0.07), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct NoteView: View {
    @ObservedObject var state: WindowState
    @State private var last = ""
    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: state.note.isEmpty ? last : state.note).font(.system(size: 13))
            if state.noteUndo { Button(tr("Undo")) { state.note = ""; state.undo() }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(.tint) }
        }
        .padding(.horizontal, 16).frame(height: 36).fixedSize()
            .glassEffect(.regular, in: Capsule()).opacity(state.note.isEmpty ? 0 : 1).animation(Motion.quick, value: state.note.isEmpty)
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
            if library.scope == "albums" && library.search.isEmpty && !library.roots.isEmpty { Button(tr("New Album…")) { state.newAlbum() }.neutral() }
            if library.problem.isEmpty && library.roots.isEmpty && !library.cardShown { Button(tr("Add Folder…")) { state.addFolder() }.buttonStyle(.borderedProminent).controlSize(.large) }
        }
        .font(.system(size: 13)).frame(width: 400)
    }
    private var title: String {
        if !library.problem.isEmpty { return tr("The library cannot be opened") }
        if library.cardShown, library.search.isEmpty, library.limits.active == 0 { return library.card?.looking == true ? tr("Reading pictures…") : tr("No pictures here") }
        if library.roots.isEmpty { return tr("Add a folder with pictures") }
        if library.scanning && library.total == 0 { return tr("Reading pictures…") }
        if library.scope == "albums" { return library.search.isEmpty ? tr("No albums yet") : tr("No album has that name") }
        if library.copiesShown && library.search.isEmpty && library.limits.active == 0 { return library.copySearch ? tr("Looking for copies…") : tr("No duplicates") }
        return library.search.isEmpty && library.limits.active == 0 ? tr("No pictures here") : tr("Nothing found")
    }
    private var text: String {
        if !library.problem.isEmpty { return library.problem }
        if library.cardShown, library.search.isEmpty, library.limits.active == 0 { return "" }
        if library.roots.isEmpty { return tr("Pictures stay where they are. Bamboo Pictures only remembers them.") }
        if library.scope == "albums" { return "" }
        if library.limits.active > 0 { return tr("Filters are on. They are in the search field.") }
        if library.search.isEmpty && library.copiesShown { return library.copySearch ? "" : tr("Every picture is in the library only once.") }
        if library.search.isEmpty && library.scope.hasPrefix("folder:") && !library.settings.subfolders { return tr("Pictures in its subfolders are left out. Include Subfolders is in the menu Sort and Group.") }
        return library.search.isEmpty && library.album(library.scopeAlbum)?.rule != nil ? tr("Nothing in the library fits the search of this album.") : library.search.isEmpty && library.scopeAlbum != 0 ? tr("Select pictures and choose Add to Album.") : ""
    }
}
