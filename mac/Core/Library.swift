import Combine
import Foundation

/// The pictures, what is shown of them and where. Same behaviour as ../src/Library.cpp.
@MainActor
final class Library: ObservableObject {
    struct Settings: Codable, Equatable {
        var mode = "tiles", group = "none", theme = "system"
        var sort = "taken", ascending = false
        var gap = 6.0, tileSize = 1.0, rowSize = 1.0
        var glass = 0.6             // how transparent the window is, 0 is solid; only on the Mac
        var wheel = "step"          // what scrolling an open picture does: step or zoom
        var viewerFilm = false      // small pictures under the open one
        var pictureSize = "fit"     // of an open one: fit, fill or actual
        var autoLook = true         // for new pictures
        var subfolders = true       // a folder shows also what is in its subfolders
        var flipped: Set<String> = []
    }

    let data: URL
    let reader: ImageReading
    private var store: Store?
    private var all: [Picture] = []
    private var haystack: [[UInt8]] = []     // for the search, same order as `all`
    private var inRoots: [Bool] = []
    private var byPath: [String: Int] = [:]
    private var byId: [Int: Int] = [:]
    private var albums: [Album] = []
    private var inAlbum: [Int: Set<Int>] = [:]
    private var shown: [Int] = []           // positions in `all`
    private var place: [Int: Int] = [:]     // id to position in `shown`
    private var anchor = 0
    private var scan: Scan?
    private var again = false
    private var watch: FolderWatch?
    private var soon: Task<Void, Never>?, saving: Task<Void, Never>?, rescanning: Task<Void, Never>?

    @Published private(set) var problem = ""
    @Published private(set) var roots: [String] = []
    @Published private(set) var total = 0
    @Published private(set) var starredCount = 0
    @Published private(set) var albumRows: [TreeRow] = []    // what the panel shows
    @Published private(set) var albumTree: [TreeRow] = []    // all albums, for menus
    @Published private(set) var folderRows: [TreeRow] = []
    @Published private(set) var selection: Set<Int> = []     // ids
    @Published private(set) var scanning = false
    @Published private(set) var scanned = 0
    @Published private(set) var settings = Settings()

    private(set) var layout = TileLayout()
    private(set) var input = TileLayout.Input()

    /// Pictures shown or their places changed.
    let layoutChanged = PassthroughSubject<Void, Never>()
    let scopeChanged = PassthroughSubject<Void, Never>()

    @Published var scope = "all" { didSet { if scope != oldValue { anchor = 0; clearSelection(); refresh(); scopeChanged.send() } } }
    @Published var search = "" { didSet { if search != oldValue { refresh(); scopeChanged.send() } } }

    @Published var filter = Filter() { didSet { if filter != oldValue { limits = filter.limits; refresh(); scopeChanged.send() } } }
    private(set) var limits = Filter.Limits()
    /// Each kind or camera of the library once.
    func present(_ what: KeyPath<Picture, String>) -> [String] {
        Set(all.indices.filter { inRoots[$0] && !all[$0].missing }.map { all[$0][keyPath: what] }).filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    init(data: URL, reader: ImageReading) {
        self.data = data
        self.reader = reader
        if let saved = try? Data(contentsOf: data.appendingPathComponent("settings.json")), let s = try? JSONDecoder().decode(Settings.self, from: saved) { settings = s }
        input.mode = TileLayout.Mode(rawValue: settings.mode) ?? .tiles
        input.gap = min(24, max(0, settings.gap))
        input.size = min(2.4, max(0.4, settings.tileSize))
        input.row = min(5, max(0.7, settings.rowSize))
        do {
            let store = try Store(folder: data)
            self.store = store
            all = try store.pictures()
            roots = try store.roots()
            albums = try store.albums()
            inAlbum = try store.albumPictures()
        } catch {
            problem = "\(error)"
            store = nil
            return
        }
        for (i, p) in all.enumerated() { byPath[p.path] = i; byId[p.id] = i }
        haystack = all.map(Self.searchText)
        rootsChanged()
        rescan()
    }

    // MARK: Asking

    var count: Int { shown.count }
    var mode: TileLayout.Mode { input.mode }
    var group: Grouping { Grouping(rawValue: settings.group) ?? .none }
    var sorting: Sorting { Sorting(rawValue: settings.sort) ?? .taken }
    /// The date that goes with the sorting, for groups and the list.
    func moment(_ p: Picture) -> Int {
        switch sorting {
        case .created: Grouping.wallClock(p.created)
        case .modified: Grouping.wallClock(p.modified)
        default: p.taken
        }
    }
    var margin: Double { TileLayout.margin(input.mode, input.gap) }
    var radius: Double { TileLayout.radius(input.gap) }
    var scopeAlbum: Int { scope.hasPrefix("album:") ? Int(scope.dropFirst(6)) ?? 0 : 0 }
    func picture(_ i: Int) -> Picture? { shown.indices.contains(i) ? all[shown[i]] : nil }
    func index(of id: Int) -> Int? { place[id] }
    func isSelected(_ i: Int) -> Bool { picture(i).map { selection.contains($0.id) } ?? false }
    func headingTitle(_ h: TileLayout.Heading) -> String { picture(h.first).map { group.title(moment($0)) } ?? "" }

    // MARK: What is shown

    /// Without upper case and accents, so "kocka" finds "Kočka".
    private static func fold(_ s: String) -> [UInt8] { Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8) }
    private static func searchText(_ p: Picture) -> [UInt8] {
        let d = Grouping.day(p.taken)
        return fold("\(p.path) \(p.camera) \(d.iso) \(d.text)")
    }
    private static func contains(_ text: [UInt8], _ word: [UInt8]) -> Bool {
        text.withUnsafeBytes { t in word.withUnsafeBytes { w in memmem(t.baseAddress!, t.count, w.baseAddress!, w.count) != nil } }
    }

    private func refresh() {
        let album: Set<Int>? = scope.hasPrefix("album:") ? albumAndInside(scopeAlbum).reduce(into: []) { $0.formUnion(inAlbum[$1] ?? []) } : nil
        let folder = scope.hasPrefix("folder:") ? String(scope.dropFirst(7)) : nil
        let starred = scope == "starred", guests = scope == "opened", guest = guest, limits = limits, inside = settings.subfolders
        let words = search.split(whereSeparator: \.isWhitespace).map { Self.fold(String($0)) }.filter { !$0.isEmpty }
        shown = all.indices.filter { i in
            guard guests ? all[i].id < 0 && all[i].folder == guest : inRoots[i], !all[i].missing, limits.passes(all[i]) else { return false }
            if starred && !all[i].starred { return false }
            if let album, !album.contains(all[i].id) { return false }
            if let folder, !(inside ? isUnder(all[i].path, folder) : all[i].folder == folder) { return false }
            return words.allSatisfy { Self.contains(haystack[i], $0) }
        }
        order()
        // A hidden picture must never stay selected, or an action would touch something nobody sees.
        if !selection.isEmpty { let kept = selection.filter { place[$0] != nil }; if kept.count != selection.count { selection = kept } }
        relayout()
    }

    private var byName: [Int] = [], nameRank: [Int] = []     // of `all`; a picture keeps its name, so only new ones are sorted in
    private func rankNames() {
        guard byName.count < all.count else { return }
        let names = all.map(\.name)
        func before(_ a: Int, _ b: Int) -> Bool { names[a].localizedStandardCompare(names[b]) == .orderedAscending }
        let new = (byName.count..<all.count).sorted(by: before)
        var out: [Int] = [], i = 0, k = 0
        out.reserveCapacity(all.count)
        while i < byName.count && k < new.count {
            if before(new[k], byName[i]) { out.append(new[k]); k += 1 } else { out.append(byName[i]); i += 1 }
        }
        out += byName[i...]; out += new[k...]
        byName = out
        nameRank = Array(repeating: 0, count: all.count)
        for n in 1..<max(1, out.count) { nameRank[out[n]] = nameRank[out[n - 1]] + (before(out[n - 1], out[n]) ? 1 : 0) }    // the same name gets the same number
    }

    /// Groups go by date, newest first unless the dates themselves ascend. Inside a group the chosen order holds.
    private func order() {
        let by = sorting, up = settings.ascending, groupsUp = by.isDate && up, g = group
        if by == .name || by == .kind { rankNames() }
        let kinds = by == .kind ? Dictionary(uniqueKeysWithValues: Set(shown.map { all[$0].kind }).sorted().enumerated().map { ($1, $0) }) : [:]
        struct Item { var group: Int, key: Int, name: Int, at: Int }
        var items = shown.map { i -> Item in
            let p = all[i], when = moment(p)
            let key = switch by {
            case .taken, .created, .modified: when
            case .added: p.id
            case .name: nameRank[i]
            case .size: p.bytes
            case .kind: kinds[p.kind] ?? 0
            case .dimensions: p.width * p.height
            }
            return Item(group: g.key(when), key: key, name: by == .kind ? nameRank[i] : 0, at: i)
        }
        items.sort { a, b in
            if a.group != b.group { return groupsUp ? a.group < b.group : a.group > b.group }
            if a.key != b.key { return up ? a.key < b.key : a.key > b.key }
            if a.name != b.name { return a.name < b.name }
            return all[a.at].path < all[b.at].path
        }
        shown = items.map(\.at)
        place = Dictionary(uniqueKeysWithValues: shown.enumerated().map { (all[$1].id, $0) })
    }

    private func relayout() {
        let g = group
        input.grouped = g != .none
        layout = TileLayout(shown.map { .init(aspect: all[$0].aspect, group: g.key(moment(all[$0]))) }, input)
        layoutChanged.send()
    }

    /// All pictures shown in one row, for the viewer.
    func filmLayout() -> TileLayout { TileLayout(shown.map { .init(aspect: all[$0].aspect, group: 0) }, .init(mode: .film)) }

    private func set(_ change: (inout Settings) -> Void) {
        var s = settings
        change(&s)
        guard s != settings else { return }
        settings = s
        input.mode = TileLayout.Mode(rawValue: s.mode) ?? .tiles
        input.gap = s.gap
        input.size = s.tileSize
        input.row = s.rowSize
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.saveSettings() }
        }
    }
    func saveSettings() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(settings).write(to: data.appendingPathComponent("settings.json"), options: .atomic)
    }
    func setMode(_ m: TileLayout.Mode) { guard m != mode else { return }; set { $0.mode = m.rawValue }; relayout() }
    func setGroup(_ g: Grouping) { guard g != group else { return }; set { $0.group = g.rawValue }; order(); relayout() }
    /// Also turns it the way that is usual for it.
    func setSort(_ s: Sorting) { guard s != sorting else { return }; set { $0.sort = s.rawValue; $0.ascending = s.usuallyAscending }; order(); relayout(); scopeChanged.send() }
    func setAscending(_ on: Bool) { guard on != settings.ascending else { return }; set { $0.ascending = on }; order(); relayout(); scopeChanged.send() }
    func setGap(_ g: Double) { let v = min(24, max(0, g.rounded())); guard v != input.gap else { return }; set { $0.gap = v }; relayout() }
    func setTileSize(_ s: Double) { let v = min(2.4, max(0.4, s)); guard v != input.size else { return }; set { $0.tileSize = v }; relayout() }
    func setRowSize(_ s: Double) { let v = min(5, max(0.7, s)); guard v != input.row else { return }; set { $0.rowSize = v }; relayout() }
    func setWheel(_ w: String) { set { $0.wheel = w } }
    func setSubfolders(_ on: Bool) {
        guard on != settings.subfolders else { return }
        set { $0.subfolders = on }
        rebuildTrees()
        if scope.hasPrefix("folder:") { refresh(); scopeChanged.send() }
    }
    func setPictureSize(_ s: String) { set { $0.pictureSize = s } }
    func setAutoLook(_ on: Bool) {
        guard on != settings.autoLook else { return }
        set { $0.autoLook = on }
        watchFolders()
        if on { rescan() } else { rescanning?.cancel(); regular?.cancel() }
    }
    func setViewerFilm(_ on: Bool) { set { $0.viewerFilm = on } }
    func setGlass(_ g: Double) { let v = min(1, max(0, (g * 100).rounded() / 100)); set { $0.glass = abs(v - 0.6) < 0.025 ? 0.6 : v } }
    func setTheme(_ t: String) { set { $0.theme = t } }
    func setPaneWidth(_ w: Double) {
        guard w >= 1, w != input.width else { return }
        input.width = w
        if mode != .film { relayout() }
    }

    // MARK: Trees of the left panel

    private func albumAndInside(_ id: Int) -> [Int] {
        var out = [id], i = 0
        while i < out.count { out += albums.filter { $0.parent == out[i] }.map(\.id); i += 1 }
        return out
    }
    func albumsInside(_ id: Int) -> Int { albumAndInside(id).count - 1 }
    func albumName(_ id: Int) -> String { albums.first { $0.id == id }?.name ?? "" }

    private func rebuildTrees() {
        var alive: Set<Int> = [], inFolder: [String: Int] = [:], stars = 0
        let away = guest.isEmpty ? 0 : guests.values.filter { !all[$0].missing && all[$0].folder == guest }.count
        if guestCount != away { guestCount = away }
        for (i, p) in all.enumerated() where inRoots[i] && !p.missing {
            alive.insert(p.id)
            if p.starred { stars += 1 }
            inFolder[p.folder, default: 0] += 1
        }
        if total != alive.count { total = alive.count }
        if starredCount != stars { starredCount = stars }

        var rows: [TreeRow] = [], tree: [TreeRow] = []
        func addAlbums(_ parent: Int, _ depth: Int, _ seen: Bool) {
            for a in albums where a.parent == parent {
                let inside = albumAndInside(a.id)
                let pictures = inside.reduce(into: Set<Int>()) { $0.formUnion(inAlbum[$1] ?? []) }.intersection(alive)
                let key = "album:\(a.id)", open = !settings.flipped.contains(key)     // albums start open
                let row = TreeRow(key: key, album: a.id, name: a.name, count: pictures.count, depth: depth, kids: inside.count > 1, open: open)
                tree.append(row)
                if seen { rows.append(row) }
                addAlbums(a.id, depth + 1, seen && open)
            }
        }
        addAlbums(0, 0, true)

        var folders: [TreeRow] = []
        for root in roots {
            var sum: [String: Int] = [:], kids: [String: Set<String>] = [:]
            for (folder, n) in inFolder where folder == root || isUnder(folder, root) {
                var f = folder
                while true {
                    sum[f, default: 0] += n
                    if f == root || f == "/" || f.isEmpty { break }
                    let up = (f as NSString).deletingLastPathComponent
                    kids[up, default: []].insert(f)
                    f = up
                }
            }
            func addFolders(_ f: String, _ depth: Int) {
                let inside = (kids[f] ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                let key = "folder:" + f, open = settings.flipped.contains(key)     // folders start closed
                folders.append(TreeRow(key: key, path: f, name: FileManager.default.displayName(atPath: f), count: (settings.subfolders ? sum : inFolder)[f] ?? 0, depth: depth, kids: !inside.isEmpty, open: open))
                if open { for k in inside { addFolders(k, depth + 1) } }
            }
            addFolders(root, 0)
        }
        // Only real changes, so typing a name in the panel is not interrupted.
        if rows != albumRows { albumRows = rows }
        if tree != albumTree { albumTree = tree }
        if folders != folderRows { folderRows = folders }
    }

    func flip(_ key: String) {
        set { if $0.flipped.remove(key) == nil { $0.flipped.insert(key) } }
        rebuildTrees()
    }

    // MARK: Albums, stars

    /// Runs a change of the index; when it fails, says so and returns false, so memory and index stay alike.
    private func write(_ work: (Store) throws -> Void) -> Bool {
        guard let store else { return false }
        do { try work(store); return true } catch { onError?("\(error)"); return false }
    }
    var onError: ((String) -> Void)?

    private func albumsEdited() {
        if let store, let a = try? store.albums() { albums = a }
        rebuildTrees()
        exportAlbums()
    }

    @discardableResult func createAlbum(_ name: String, parent: Int) -> Int {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var id = 0
        guard !n.isEmpty, write({ id = try $0.addAlbum(n, parent: parent) }) else { return 0 }
        if parent != 0 { set { $0.flipped.remove("album:\(parent)") } }
        albumsEdited()
        return id
    }
    func renameAlbum(_ id: Int, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, write({ try $0.renameAlbum(id, n) }) else { return }
        albumsEdited()
    }
    func deleteAlbum(_ id: Int) {
        let gone = albumAndInside(id)
        guard write({ try $0.deleteAlbums(gone) }) else { return }
        for a in gone { inAlbum[a] = nil }
        let wasShown = gone.contains(scopeAlbum)
        albumsEdited()
        if wasShown { scope = "all" }
    }

    /// nil = the selected pictures.
    /// What is not in the library has no stars and albums.
    private func chosen(_ index: Int?) -> Set<Int> { (index.map { picture($0).map { [$0.id] } ?? [] } ?? selection).filter { $0 > 0 } }

    func addToAlbum(_ album: Int, _ index: Int? = nil) {
        let ids = chosen(index)
        guard write({ try $0.setInAlbum(album, ids, true) }) else { return }
        inAlbum[album, default: []].formUnion(ids)
        if scopeAlbum != 0 { refresh() }
        rebuildTrees()
        exportAlbums()
    }
    func removeFromAlbum(_ album: Int, _ index: Int? = nil) {
        // The view of an album also shows the albums inside it, so the picture has to leave those too.
        let ids = chosen(index)
        for a in albumAndInside(album) where write({ try $0.setInAlbum(a, ids, false) }) { inAlbum[a]?.subtract(ids) }
        refresh()
        rebuildTrees()
        exportAlbums()
    }
    func star(_ index: Int? = nil) {
        let ids = chosen(index)
        // One picture without a star is enough to give it to all.
        let on = ids.contains { byId[$0].map { !all[$0].starred } ?? false }
        guard !ids.isEmpty, write({ try $0.setStarred(ids, on) }) else { return }
        for id in ids { if let i = byId[id] { all[i].starred = on } }
        if scope == "starred" { refresh() } else { layoutChanged.send() }
        rebuildTrees()
    }

    /// The index can be rebuilt from the files, the albums cannot. So they are also kept as readable text.
    private func exportAlbums() {
        func tree(_ parent: Int) -> [[String: Any]] {
            albums.filter { $0.parent == parent }.map { a in
                ["name": a.name, "pictures": (inAlbum[a.id] ?? []).compactMap { byId[$0].map { all[$0].path } }.sorted(), "albums": tree(a.id)]
            }
        }
        if let d = try? JSONSerialization.data(withJSONObject: ["version": 1, "albums": tree(0)], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            try? d.write(to: data.appendingPathComponent("albums.json"), options: .atomic)
        }
    }

    // MARK: Selection

    /// With range everything from the last touched picture to this one is added. Without a start, this one becomes it.
    func toggle(_ i: Int, range: Bool) {
        guard let p = picture(i) else { return }
        var s = selection
        if range, !s.isEmpty, let from = place[anchor] {
            for k in min(from, i)...max(from, i) { s.insert(all[shown[k]].id) }
        } else if range || s.remove(p.id) == nil {
            s.insert(p.id)
        }
        anchor = p.id
        selection = s
    }
    func selectAll() { selection = Set(place.keys) }
    func clearSelection() { if !selection.isEmpty { selection = [] } }

    // MARK: Folders

    private func rootsChanged() {
        inRoots = all.map { p in p.id > 0 && roots.contains { isUnder(p.path, $0) } }
        watchFolders()
        refresh()
        rebuildTrees()
    }
    private func watchFolders() { watch = settings.autoLook ? FolderWatch(roots) { [weak self] in Task { @MainActor in self?.rescanSoon() } } : nil }
    /// Network folders do not report what other computers change, so the folders are also read by the clock. A slow one less often.
    static var lookEvery = 300.0
    private var regular: Task<Void, Never>?, scanStart = Date()
    private func lookLater() {
        regular?.cancel()
        guard settings.autoLook, !roots.isEmpty else { return }
        let wait = min(3600, max(Self.lookEvery, 20 * Date().timeIntervalSince(scanStart)))
        regular = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.rescan() }
        }
    }
    private func rescanSoon() {
        rescanning?.cancel()
        rescanning = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { self?.rescan() }
        }
    }
    func addFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else { return }
        if !roots.contains(path) {
            guard write({ try $0.setRoot(path, true); roots = try $0.roots() }) else { return }
            rootsChanged()
        }
        rescan()
    }
    func removeFolder(_ path: String) {
        guard write({ try $0.setRoot(path, false); roots = try $0.roots() }) else { return }
        rootsChanged()
        let folder = String(scope.dropFirst(7))
        if scope.hasPrefix("folder:"), folder == path || isUnder(folder, path) { scope = "all" }
    }

    func rescan() {
        guard scan == nil else { again = true; return }
        guard store != nil, !roots.isEmpty else { return }
        let s = Scan(roots: roots, known: Dictionary(uniqueKeysWithValues: all.filter { $0.id > 0 }.map { ($0.path, Scan.Known(id: $0.id, modified: $0.modified, bytes: $0.bytes, created: $0.created)) }), reader: reader)
        scan = s
        scanStart = Date()
        scanning = true
        scanned = 0
        Thread.detachNewThread { [weak self] in
            let result = s.run { batch in DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(batch) } } }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(s, result) } }
        }
    }
    func stop() { scan?.stop = true; saving?.cancel(); saveSettings() }

    // MARK: A picture opened from the system

    /// What the window has to tell or to show.
    enum News: Equatable { case opened(Int), trashed(Int), cannotTrash(Int, String), deleted(Int), restored(Int?, Int), failed(String) }
    var onNews: ((News) -> Void)?

    /// A folder opened from the system: its pictures can be seen, but they are not in the library. They have negative ids.
    @Published private(set) var guest = ""
    @Published private(set) var guestCount = 0
    private var guests: [String: Int] = [:]      // by path, positions in `all`
    private var lastGuest = 0, guestTurn = 0

    /// In a folder of the library the picture is shown there. Any other folder is only looked at: nothing of it is written down.
    func open(_ url: URL) {
        let path = url.standardizedFileURL.path, name = url.lastPathComponent
        guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: Scan.keys), v.isDirectory == true || v.isRegularFile == true else { onNews?(.failed("\(name) is not there")); return }
        if v.isDirectory == true { addFolder(url); return }
        let p = Metadata.read(Scan.fresh(path, v), with: reader), folder = p.folder
        guard p.readable || Metadata.suffixes.contains(url.pathExtension.lowercased()) else { onNews?(.failed("\(name) is not a picture this app can read")); return }
        search = ""
        filter = Filter()
        // A scan leaves some folders out.
        var root = roots.first { r in isUnder(path, r) && !path.dropFirst(r.count).split(separator: "/").contains { $0.hasPrefix(".") || Scan.never.contains(String($0)) || $0.hasSuffix(".photoslibrary") } }
        if root != nil {
            if let i = byPath[path], !all[i].missing, all[i].modified == p.modified {} else { take([p]) }
            if byPath[path] == nil { root = nil }       // the index could not be written
        }
        let id: Int, place: String
        if let root {
            id = all[byPath[path]!].id
            var up = folder, open: Set<String> = []     // so that its row is seen
            while isUnder(up, root) { up = (up as NSString).deletingLastPathComponent; open.insert("folder:" + up) }
            set { $0.flipped.formUnion(open) }
            place = "folder:" + folder
        } else {
            guest = folder
            takeGuests([p])
            id = all[guests[path]!].id
            place = "opened"
            readGuests()
        }
        if scope != place { scope = place } else { anchor = 0; clearSelection(); refresh(); scopeChanged.send() }
        rebuildTrees()
        if let i = index(of: id) { onNews?(.opened(i)) }
    }
    private func takeGuests(_ found: [Picture]) {
        for var p in found {
            if let i = guests[p.path] {
                p.id = all[i].id
                all[i] = p
                haystack[i] = Self.searchText(p)
            } else {
                lastGuest -= 1
                p.id = lastGuest
                guests[p.path] = all.count
                byId[p.id] = all.count
                all.append(p)
                haystack.append(Self.searchText(p))
                inRoots.append(false)
            }
        }
    }
    /// The other pictures of the folder, without those in its subfolders.
    private func readGuests() {
        guestTurn += 1
        let turn = guestTurn, folder = guest, reader = reader
        let known = guests.values.filter { !all[$0].missing }.reduce(into: [String: [Int]]()) { $0[all[$1].path] = [all[$1].modified, all[$1].bytes] }
        Thread.detachNewThread { [weak self] in
            let found = Scan.inside(folder), seen = Set(found.map(\.path)), new = found.filter { known[$0.path] != [$0.modified, $0.bytes] }
            for start in stride(from: 0, through: new.count, by: 200) {
                let part = Array(new[start..<min(new.count, start + 200)]), last = start + 200 > new.count
                let out = UnsafeMutableBufferPointer<Picture>.allocate(capacity: part.count)
                _ = out.initialize(from: part)
                nonisolated(unsafe) let slots = out
                DispatchQueue.concurrentPerform(iterations: part.count) { slots[$0] = Metadata.read(part[$0], with: reader) }
                let read = Array(out)
                out.deinitialize(); out.deallocate()
                let going = DispatchQueue.main.sync { MainActor.assumeIsolated { () -> Bool in
                    guard let self, self.guestTurn == turn else { return false }
                    self.takeGuests(read)
                    let gone = last ? self.guests.values.map { self.all[$0] }.filter { !$0.missing && $0.folder == folder && !seen.contains($0.path) && Metadata.suffixes.contains(($0.path as NSString).pathExtension.lowercased()) }.map(\.id) : []
                    if !gone.isEmpty { self.setMissing(gone, true) } else if !read.isEmpty { self.refresh(); self.rebuildTrees() }
                    return true
                } }
                if !going { return }
            }
        }
    }
    func keepGuest() {
        guard !guest.isEmpty else { return }
        let folder = guest
        guest = ""
        addFolder(URL(fileURLWithPath: folder))
        scope = "folder:" + folder
        rebuildTrees()
    }

    // MARK: The Trash

    private struct Gone: Sendable { var id: Int, path: String, bin = "" }
    private var undoing: [[Gone]] = [], refused: [Gone] = [], moving = false
    private var touched: Set<String> = []        // deleted or brought back while a scan runs, which does not know it
    var canUndo: Bool { !undoing.isEmpty }

    /// In the order they are shown. nil = the selected ones.
    func pictures(_ index: Int?) -> [Picture] { index.map { picture($0).map { [$0] } ?? [] } ?? shown.map { all[$0] }.filter { selection.contains($0.id) } }

    /// Only marked: when the file comes back, its star and albums come back with it.
    private func setMissing(_ ids: [Int], _ on: Bool) {
        for id in ids { if let i = byId[id] { all[i].missing = on; if scan != nil { touched.insert(all[i].path) } } }
        let stored = ids.filter { $0 > 0 }
        if !stored.isEmpty { _ = write { try $0.setMissing(stored, on) } }
        refresh()
        rebuildTrees()
    }
    func trash(_ index: Int? = nil) { remove(pictures(index).map { Gone(id: $0.id, path: $0.path) }, forever: false) }
    /// Those that `cannotTrash` told of.
    func deleteForever() { let r = refused; refused = []; remove(r, forever: true) }

    private func remove(_ files: [Gone], forever: Bool) {
        guard !files.isEmpty, !moving else { return }
        moving = true
        Thread.detachNewThread { [weak self] in
            let fm = FileManager.default
            var gone: [Gone] = [], kept: [Gone] = [], problem = ""
            for var g in files {
                do {
                    let url = URL(fileURLWithPath: g.path)
                    if forever { try fm.removeItem(at: url) } else {
                        var bin: NSURL?
                        try fm.trashItem(at: url, resultingItemURL: &bin)
                        g.bin = bin?.path ?? ""
                    }
                    gone.append(g)
                } catch {
                    if !fm.fileExists(atPath: g.path) { gone.append(g) }
                    else if !forever && (error as? CocoaError)?.code == .featureUnsupported { kept.append(g) }
                    else { problem = error.localizedDescription }
                }
            }
            let (out, left, text) = (gone, kept, problem)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.moving = false
                if !out.isEmpty { self.setMissing(out.map(\.id), true) }
                let back = out.filter { !$0.bin.isEmpty }
                if !back.isEmpty { self.undoing.append(back) }
                if !out.isEmpty { self.onNews?(forever ? .deleted(out.count) : .trashed(out.count)) }
                if !text.isEmpty { self.onNews?(.failed(text)) }
                if let first = left.first { self.refused = left; self.onNews?(.cannotTrash(left.count, (first.path as NSString).lastPathComponent)) }
            } }
        }
    }
    /// Brings the last ones back from the Trash.
    func undo() {
        guard !moving, let files = undoing.popLast() else { return }
        moving = true
        Thread.detachNewThread { [weak self] in
            var back: [Int] = [], lost = ""
            for g in files {
                // moveItem never writes over another file
                do { try FileManager.default.moveItem(atPath: g.bin, toPath: g.path); back.append(g.id) } catch { lost = (g.path as NSString).lastPathComponent }
            }
            let (ids, name) = (back, lost)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.moving = false
                if !ids.isEmpty { self.setMissing(ids, false); self.onNews?(.restored(ids.compactMap { self.index(of: $0) }.min(), ids.count)) }
                if !name.isEmpty { self.onNews?(.failed("\(name) could not be brought back. Look for it in the Trash.")) }
            } }
        }
    }

    private func take(_ found: [Picture]) {
        var batch = found
        guard write({ try $0.save(&batch) }) else { scan?.stop = true; return }
        for p in batch {
            if let i = byPath[p.path] {
                all[i] = p
                haystack[i] = Self.searchText(p)
            } else {
                byPath[p.path] = all.count
                byId[p.id] = all.count
                all.append(p)
                haystack.append(Self.searchText(p))
                inRoots.append(roots.contains { isUnder(p.path, $0) })
            }
        }
        scanned += batch.count
        if soon == nil {
            soon = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                self?.soon = nil
                self?.refresh()
                self?.rebuildTrees()
            }
        }
    }

    private func finish(_ s: Scan, _ result: Scan.Result) {
        if !s.stop {
            var gone: [Int] = [], back: [Int] = []
            for i in all.indices {
                let p = all[i]
                guard p.id > 0, !touched.contains(p.path), s.roots.contains(where: { isUnder(p.path, $0) }), !result.skipped.contains(where: { isUnder(p.path, $0) }) else { continue }
                let missing = !result.seen.contains(p.path)
                if missing == p.missing { continue }
                all[i].missing = missing
                if missing { gone.append(p.id) } else { back.append(p.id) }
            }
            // Only marked, not removed: when the file comes back, its star and albums come back with it.
            _ = write { try $0.setMissing(gone, true); try $0.setMissing(back, false) }
            _ = write { try $0.setCreated(result.created) }
            for (id, t) in result.created { if let i = byId[id] { all[i].created = t } }
            if !gone.isEmpty || !back.isEmpty || scanned > 0 || !result.created.isEmpty {
                soon?.cancel(); soon = nil
                refresh()
                rebuildTrees()
            }
        }
        if !touched.isEmpty { touched = []; again = true }
        scan = nil
        scanning = false
        if again { again = false; rescan() } else { lookLater() }
    }
}

/// Settings written by an older version lack the newer ones: each value is read by itself.
extension Library.Settings {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ to: inout T) { if let v = try? c.decode(T.self, forKey: key) { to = v } }
        read(.mode, &mode); read(.group, &group); read(.theme, &theme); read(.sort, &sort); read(.ascending, &ascending)
        read(.gap, &gap); read(.tileSize, &tileSize); read(.rowSize, &rowSize)
        read(.wheel, &wheel); read(.viewerFilm, &viewerFilm); read(.subfolders, &subfolders); read(.pictureSize, &pictureSize); read(.autoLook, &autoLook); read(.flipped, &flipped)
    }
}
