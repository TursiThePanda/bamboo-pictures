import Combine
import Foundation
import UniformTypeIdentifiers

/// The pictures, what is shown of them and where. Same behaviour as ../src/Library.cpp.
@MainActor
final class Library: ObservableObject {
    struct NamedLook: Codable, Equatable, Sendable { var name: String, look: Edits.Look }
    struct Settings: Codable, Equatable {
        var mode = "tiles", group = "none", theme = "system"
        var sort = "taken", ascending = false
        var gap = 6.0, tileSize = 1.0, rowSize = 1.0
        var glass = 0.6             // how transparent the window is, 0 is solid; only on the Mac
        var wheel = "step"          // what scrolling an open picture does: step or zoom
        var videoApp = ""           // the id of the app that opens videos; "" = this one
        var viewerFilm = false      // small pictures under the open one
        var pictureSize = "fit"     // of an open one: fit, fill or actual
        var autoLook = true         // for new pictures
        var slides = true           // all animations; the name is from the time when only the next picture moved
        var panelWidth = 232.0      // of the left panel
        var hiddenSections: [String] = []   // of the left panel: albums, folders, and single ones as album:3 or folder:/path
        var drawings = false        // SVG and icons
        var highlight = "accent"    // the colour of what is chosen; only on the Mac
        var cache = 2000            // the most the small pictures may take on the disk, in MB; only on the Mac
        var map = false             // the details show where a picture was taken; the map comes from the net
        var subfolders = true       // a folder shows also what is in its subfolders
        var flipped: Set<String> = []
        var start = "all"         // shown after the start: all, last, albums, starred, album:3 or folder:/path
        var last = "all"          // the place shown last
        var looks: [NamedLook] = []         // presets of light and colour
        var quietCopies: [String] = []      // folders that do not tell of duplicates in them and below; with "=" in front only the folder itself
    }

    let data: URL
    let reader: ImageReading
    var store: Store?
    var all: [Picture] = []
    private(set) var hasVideos = false
    private var haystack: [[UInt8]] = []     // for the search, same order as `all`
    var inRoots: [Bool] = []
    private var byPath: [String: Int] = [:]
    private var twinRows: Set<Int> = []      // second rows of a picture, never shown
    var byId: [Int: Int] = [:]
    var albums: [Album] = []
    var inAlbum: [Int: Set<Int>] = [:]
    var ownOrder: [Int: [Int]] = [:]     // of albums, read when it is needed
    private var starredFolders: Set<String> = []
    private var covers: [String: Int] = [:]      // a picture for each album and each folder with a star
    var shown: [Int] = []           // positions in `all`
    private var place: [Int: Int] = [:]     // id to position in `shown`
    private var anchor = 0
    private var scan: Scan?
    private var again = false
    private var watch: FolderWatch?
    // Used in LibraryCopies.swift
    var sums: [Int: Sum] = [:]              // by picture
    var spots: [Int: Spot] = [:]            // the same, see Places.swift
    var placeStop: CopyStop?
    @Published var placesRead = 0
    @Published var placesToRead = 0         // 0: nothing is read
    let spotsChanged = PassthroughSubject<Void, Never>()
    var choices: [String: [Int]] = [:]        // as in Store.choices
    var settled: Set<String> = []       // sums of those that all stayed when the duplicates were opened; a row does not jump away under the mouse
    var copies: [Copy] = [], copyOf: [Int: Int] = [:]       // id to position in `copies`
    var copyStop: CopyStop?                 // of the search that runs
    let copyQueue = DispatchQueue(label: "copies", qos: .utility)
    var spareBytes = 0
    @Published var spare = 0                // copies that are proposed to go, in the whole library
    @Published var shownSpare = 0           // of what is shown
    @Published var folderCopiesDeep = false // counted in its subfolders too; false when it has none
    @Published var folderCopies = 0         // to tell about above the pictures of the shown folder
    @Published var copySearch = false
    @Published var copiesRead = 0
    @Published var copiesToRead = 0
    @Published var comparing = false        // before they go to the Trash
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
    @Published private(set) var readingNew = false     // the scan has found something and reads it
    @Published private(set) var settings = Settings()

    private(set) var layout = TileLayout()
    private(set) var input = TileLayout.Input()

    /// Pictures shown or their places changed.
    let layoutChanged = PassthroughSubject<Void, Never>()
    let scopeChanged = PassthroughSubject<Void, Never>()

    @Published var scope = "all" { didSet { if scope != oldValue { settled = Set(copies.filter(\.all).map(\.sum)); stopCopies(); if scope != "opened" && !copiesShown && !cardShown { set { $0.last = scope } }; anchor = 0; clearSelection(); refresh(); lookForCopies(); scopeChanged.send(); if scope == "starred" { lookForFolders() } } } }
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
            // The app ended while a folder was being renamed. A disk that is not connected leaves it for the next time.
            for (from, to) in try store.openMoves() {
                if FileManager.default.fileExists(atPath: from) { try store.forgetMove(from) }
                else if FileManager.default.fileExists(atPath: to) { try store.moveFolder(from, to); followRename(from, to) }
            }
            try read()
        } catch {
            problem = "\(error)"
            store = nil
            all = []; roots = []; albums = []; inAlbum = [:]; starredFolders = []; sums = [:]; spots = [:]     // half a library would look like lost albums
            return
        }
        // A new library beside the text of an old one: the text is all that is left of its albums, so it is put aside for good.
        let text = data.appendingPathComponent("albums.json")
        if store?.made == true, FileManager.default.fileExists(atPath: text.path) {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"
            try? FileManager.default.moveItem(at: text, to: data.appendingPathComponent("albums-before-\(f.string(from: Date())).json"))
        }
        sortRows()
        rootsChanged()
        rescan()
    }

    private func read() throws {
        guard let store else { return }
        all = try store.pictures()
        roots = try store.roots()
        albums = try store.albums()
        inAlbum = try store.albumPictures()
        starredFolders = try store.starredFolders()
        sums = try store.sums()
        spots = try store.spots()
        choices = try store.choices()
        ownOrder = [:]
    }
    private func sortRows() {
        byId = [:]; byPath = [:]; twinRows = []
        // Two rows of one picture, whose names look the same but are written with other signs: the one that is there, else the older one.
        for (i, p) in all.enumerated() {
            byId[p.id] = i
            if let old = byPath[p.path], !all[old].missing || p.missing { all[i].missing = true; twinRows.insert(i) } else {
                if let old = byPath[p.path] { twinRows.insert(old) }
                byPath[p.path] = i
            }
        }
        // What was given to the second row belongs to the picture.
        for i in twinRows {
            guard let kept = byPath[all[i].path], let store else { continue }
            let (from, to) = (all[i].id, all[kept].id)
            if all[i].starred, (try? store.setStarred([to], true)) != nil { all[kept].starred = true; all[i].starred = false; try? store.setStarred([from], false) }
            for (a, ids) in inAlbum where ids.contains(from) {
                if (try? store.setInAlbum(a, [to], true)) != nil { inAlbum[a]!.insert(to); inAlbum[a]!.remove(from); try? store.setInAlbum(a, [from], false) }
            }
        }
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
    /// Also those that are not shown now.
    /// Those in the added folders. `all` also has the ones of folders that were removed, for the day they come back.
    var present: [Picture] { all.indices.filter { inRoots[$0] && all[$0].id > 0 && !all[$0].missing }.map { all[$0] } }
    func known(_ id: Int) -> Picture? { byId[id].map { all[$0] } }
    func isSelected(_ i: Int) -> Bool { picture(i).map { selection.contains($0.id) } ?? false }
    func headingTitle(_ h: TileLayout.Heading) -> String {
        guard let p = picture(h.first) else { return "" }
        if copiesShown { return p.name }
        guard shownGroup == .folder else { return shownGroup.title(moment(p)) }
        let f = Self.folder(p.path), name = String(Self.last(f))
        return twins.contains(name) ? "\(Self.last(Self.folder(f))) / \(name)" : name     // which of them
    }
    /// The folders above the one of a heading, from the added folder down: a folder named by a date does not tell where it is from.
    func headingPlace(_ h: TileLayout.Heading) -> [String] {
        guard shownGroup == .folder, !copiesShown, let p = picture(h.first) else { return [] }
        let f = String(Self.folder(p.path))
        guard let root = roots.filter({ isUnder(f, $0) && f != $0 }).min(by: { $0.count < $1.count }) else { return [] }
        let name = rootNames[root] ?? Self.shownName(root); rootNames[root] = name
        return [name] + f.dropFirst(root.count).split(separator: "/").dropLast().map(String.init)
    }
    /// The name alone where the folders above it are shown too.
    func headingName(_ h: TileLayout.Heading) -> String { headingPlace(h).isEmpty ? headingTitle(h) : picture(h.first).map { String(Self.last(Self.folder($0.path))) } ?? "" }
    private var rootNames: [String: String] = [:]
    /// macOS shows some folders under a name in the user's language. Only those of the user and the system have one, and only the
    /// disk of the system is asked: a server that does not answer would hold the window.
    private static func shownName(_ path: String) -> String {
        path.hasPrefix("/Volumes/") || path.hasPrefix("/Network/") ? (path as NSString).lastPathComponent : FileManager.default.displayName(atPath: path)
    }
    private var twins: Set<String> = []     // names that more than one of the shown folders has
    private static func folder(_ path: String) -> Substring { folder(path[...]) }
    private static func folder(_ path: Substring) -> Substring { path.utf8.lastIndex(of: 47).map { path[..<$0] } ?? "" }
    private static func last(_ path: Substring) -> Substring { path.utf8.lastIndex(of: 47).map { path[path.utf8.index(after: $0)...] } ?? path }

    // MARK: What is shown

    /// Without upper case and accents, so "kocka" finds "Kočka".
    private static func fold(_ s: String) -> [UInt8] { Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8) }
    /// The path from the folder of the library on. What is above it, such as /Users/anna, would fit every picture.
    private func searchText(_ p: Picture) -> [UInt8] {
        let d = Grouping.day(p.taken)
        let top = roots.filter { isUnder(p.path, $0) }.min { $0.utf8.count < $1.utf8.count } ?? p.folder
        let path = p.path.dropFirst((top as NSString).deletingLastPathComponent.count)
        return Self.fold("\(path) \(p.camera) \(d.searchText)")
    }
    private static func contains(_ text: [UInt8], _ word: [UInt8]) -> Bool {
        text.withUnsafeBytes { t in word.withUnsafeBytes { w in memmem(t.baseAddress!, t.count, w.baseAddress!, w.count) != nil } }
    }

    private static func words(_ text: String) -> [[UInt8]] { text.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }.filter { !$0.isEmpty } }

    /// Tells whether a picture, by its position in `all`, is in a place. nil = all of them are.
    private func belongs(_ scope: String, _ depth: Int = 0) -> ((Int) -> Bool)? {
        if scope == "all" { return nil }
        if scope == "starred" { return { [all] in all[$0].starred } }
        if scope.hasPrefix("folder:") {
            let folder = String(scope.dropFirst(7)), inside = settings.subfolders
            return { [all] in inside ? isUnder(all[$0].path, folder) : all[$0].folder == folder }
        }
        if scope.hasPrefix("duplicates") {
            let folder = String(scope.dropFirst(11))
            let inside = settings.subfolders
            return { [all, copyOf] in copyOf[all[$0].id] != nil && (folder.isEmpty || (inside ? isUnder(all[$0].path, folder) : all[$0].folder == folder)) }
        }
        guard scope.hasPrefix("album:"), depth < 8, let album = album(Int(scope.dropFirst(6)) ?? 0) else { return { _ in false } }
        if let rule = album.rule {
            let limits = rule.filter.limits, words = Self.words(rule.search), within = belongs(rule.within, depth + 1)
            return { [all, haystack] i in limits.passes(all[i]) && within?(i) ?? true && words.allSatisfy { Self.contains(haystack[i], $0) } }
        }
        let ids = albumAndInside(album.id).reduce(into: Set<Int>()) { $0.formUnion(inAlbum[$1] ?? []) }
        return { [all] in ids.contains(all[$0].id) }
    }
    /// The albums that hold a picture, the smart ones too. Not those that only have such an album in them.
    func albums(of id: Int) -> [Album] {
        guard id > 0, let i = byId[id] else { return [] }
        return albums.filter { a in a.rule == nil ? inAlbum[a.id]?.contains(id) == true : belongs("album:\(a.id)")?(i) == true }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Albums and folders as tiles

    @Published private(set) var cards: [Card] = []
    private(set) var cardLayout = CardLayout()
    /// The film strip has no room above its large picture; the overview of albums has nothing else to show.
    var film: Bool { mode == .film && scope != "albums" && !copiesShown }
    /// Copies always have a row each, with all that tells them apart.
    private var wantedMode: TileLayout.Mode { copiesShown ? .list : TileLayout.Mode(rawValue: settings.mode) ?? .tiles }
    var length: Double { film ? layout.length : max(layout.length, cardLayout.bottom > 0 ? cardLayout.bottom + CardLayout.pad : 0) }

    /// With videos among them they are not all pictures.
    func amount(_ n: Int) -> String { hasVideos ? trn("%n items", n) : trn("%n pictures", n) }
    private func card(_ a: Album) -> Card {
        let count = albumTree.first { $0.album == a.id }?.count ?? 0, inside = albums.filter { $0.parent == a.id }.count
        let pictures = count == 0 ? tr("No pictures") : amount(count)
        return Card(key: "album:\(a.id)", kind: a.rule == nil ? .album : .smart, name: a.name, detail: pictures + (inside == 0 ? "" : inside == 1 ? ", 1 album" : ", \(inside) albums"),
                    count: count, cover: covers["album:\(a.id)"].flatMap { byId[$0] }.map { all[$0] }, starred: a.starred)
    }
    private var awayFolders: Set<String> = []
    /// Asked beside the window: a server that does not answer takes its time.
    private func lookForFolders() {
        let ask = starredFolders
        guard !ask.isEmpty else { return }
        Thread.detachNewThread { [weak self] in
            let gone = ask.filter { !FileManager.default.fileExists(atPath: $0) }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.awayFolders != gone else { return }
                self.awayFolders = gone
                self.makeCards()
                self.layoutChanged.send()
            } }
        }
    }
    private func makeCards() {
        var new: [Card] = []
        let words = Self.words(search)
        if scope == "albums" { new = albums.filter { words.isEmpty ? $0.parent == 0 : true }.map(card) }
        else if limits.active == 0, scope == "starred" {
            new = albums.filter(\.starred).map(card) + starredFolders.filter { f in roots.contains { f == $0 || isUnder(f, $0) } }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { f in
                let count = folderCounts[f] ?? 0
                let gone = awayFolders.contains(f)
                return Card(key: "folder:" + f, kind: .folder, name: (f as NSString).lastPathComponent, detail: gone ? tr("Folder, not connected") : count == 0 ? tr("Folder, no pictures") : tr("Folder") + ", " + amount(count),
                            count: count, cover: covers["folder:" + f].flatMap { byId[$0] }.map { all[$0] }, starred: true, away: gone)
            }
        } else if limits.active == 0, scopeAlbum != 0 { new = albums.filter { $0.parent == scopeAlbum }.map(card) }
        if !words.isEmpty { new = new.filter { c in let n = Self.fold(c.name); return words.allSatisfy { Self.contains(n, $0) } } }
        if new != cards { cards = new }
    }

    func refresh() {
        hasVideos = all.contains { $0.length > 0 && !$0.missing }
        makeCopies()
        let guests = scope == "opened" || cardShown, card = cardShown ? String(scope.dropFirst(7)) : "", guest = guest, limits = limits, words = Self.words(search), belongs = guests ? nil : belongs(scope)
        shown = scope == "albums" ? [] : all.indices.filter { i in
            guard guests ? all[i].id < 0 && (card.isEmpty ? all[i].folder == guest : isUnder(all[i].path, card)) : inRoots[i], !all[i].missing, limits.passes(all[i]) else { return false }
            if let belongs, !belongs(i) { return false }
            return words.allSatisfy { Self.contains(haystack[i], $0) }
        }
        // The same files stay together, also when only one of them fits.
        if copiesShown { shown = Set(shown.compactMap { copyOf[all[$0].id] }).flatMap { copies[$0].ids.map { byId[$0]! } } }
        order()
        makeCards()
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

    /// Groups go by date, newest first unless the dates themselves ascend, or by folder from A to Z. Inside a group the chosen order holds.
    private func order() {
        if inOwnOrder {
            // Pictures that came later have no place yet and go to the end, the oldest first.
            let rank = Dictionary(uniqueKeysWithValues: order(of: scopeAlbum).enumerated().map { ($1, $0) })
            shown.sort { a, b in
                let x = rank[all[a].id] ?? Int.max, y = rank[all[b].id] ?? Int.max
                return x != y ? x < y : all[a].taken != all[b].taken ? all[a].taken < all[b].taken : all[a].path < all[b].path
            }
            place = Dictionary(uniqueKeysWithValues: shown.enumerated().map { (all[$1].id, $0) })
            return
        }
        let by = sorting, up = settings.ascending, g = shownGroup, groupsUp = g == .folder || by.isDate && up
        if by == .name || by == .kind { rankNames() }
        let kinds = by == .kind ? Dictionary(uniqueKeysWithValues: Set(shown.map { all[$0].kind }).sorted().enumerated().map { ($1, $0) }) : [:]
        var folders: [Substring: Int] = [:]     // its place among the shown ones
        twins = []
        if g == .folder {
            for i in shown { folders[Self.folder(all[i].path)] = 0 }
            let names = folders.keys.map { ($0, String(Self.last($0))) }.sorted { a, b in
                let c = a.1.localizedStandardCompare(b.1)
                return c == .orderedSame ? a.0 < b.0 : c == .orderedAscending
            }
            var seen: Set<String> = []
            for (n, f) in names.enumerated() { folders[f.0] = n; if !seen.insert(f.1).inserted { twins.insert(f.1) } }
        }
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
            return Item(group: g == .folder ? folders[Self.folder(p.path)] ?? 0 : g.key(when), key: key, name: by == .kind ? nameRank[i] : 0, at: i)
        }
        items.sort { a, b in
            if a.group != b.group { return groupsUp ? a.group < b.group : a.group > b.group }
            if a.key != b.key { return up ? a.key < b.key : a.key > b.key }
            if a.name != b.name { return a.name < b.name }
            return all[a.at].path < all[b.at].path
        }
        shown = items.map(\.at)
        if copiesShown {        // each group where its first one would be, those that stay whole at the end
            var open: [Int] = [], whole: [Int] = [], seen: Set<Int> = []
            for i in shown {
                guard let n = copyOf[all[i].id], seen.insert(n).inserted else { continue }
                let at = copies[n].ids.map { byId[$0]! }
                if settled.contains(copies[n].sum) { whole += at } else { open += at }
            }
            shown = open + whole
        }
        place = Dictionary(uniqueKeysWithValues: shown.enumerated().map { (all[$1].id, $0) })
    }

    func relayout() {
        let g = shownGroup, same = copiesShown
        input.mode = wantedMode
        input.tall = same
        input.grouped = same || g != .none
        cardLayout = film ? CardLayout() : CardLayout(cards.count, width: input.width, size: input.size)
        input.top = cardLayout.bottom > 0 ? cardLayout.bottom + 22 - margin : 0
        countCopies()
        if folderCopies > 0 && !input.grouped { input.top = copyLine + 48 - margin }
        var folder: Substring = "", n = 0
        layout = TileLayout(shown.map { i in
            let p = all[i]
            if same { return .init(aspect: p.aspect, group: copyOf[p.id] ?? -1) }
            guard g == .folder else { return .init(aspect: p.aspect, group: g.key(moment(p))) }
            let f = Self.folder(p.path)
            if f != folder { folder = f; n += 1 }       // they already stand together
            return .init(aspect: p.aspect, group: n)
        }, input)
        layoutChanged.send()
    }

    /// Where the line that tells of duplicates begins, below the strip that moves the window.
    var copyLine: Double { max(10, margin) }

    /// All pictures shown in one row, for the viewer.
    func filmLayout() -> TileLayout { TileLayout(shown.map { .init(aspect: all[$0].aspect, group: 0) }, .init(mode: .film)) }

    func set(_ change: (inout Settings) -> Void) {
        var s = settings
        change(&s)
        guard s != settings else { return }
        settings = s
        input.mode = wantedMode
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
    func setMode(_ m: TileLayout.Mode) { guard m != mode, !copiesShown else { return }; set { $0.mode = m.rawValue }; relayout() }
    func setGroup(_ g: Grouping) { guard g != group else { return }; set { $0.group = g.rawValue }; order(); relayout() }
    /// Also turns it the way that is usual for it.
    func setSort(_ s: Sorting) {
        if inOwnOrder { setOwnOrder(false); if s == sorting { return } }
        guard s != sorting else { return }; set { $0.sort = s.rawValue; $0.ascending = s.usuallyAscending }; order(); relayout(); scopeChanged.send()
    }
    func setAscending(_ on: Bool) { guard on != settings.ascending else { return }; set { $0.ascending = on }; order(); relayout(); scopeChanged.send() }
    func setGap(_ g: Double) { let v = min(24, max(0, g.rounded())); guard v != input.gap else { return }; set { $0.gap = v }; relayout() }
    func setTileSize(_ s: Double) { let v = min(2.4, max(0.4, s)); guard v != input.size else { return }; set { $0.tileSize = v }; relayout() }
    func setRowSize(_ s: Double) { let v = min(5, max(0.7, s)); guard v != input.row else { return }; set { $0.rowSize = v }; relayout() }
    func setWheel(_ w: String) { set { $0.wheel = w } }
    func setSubfolders(_ on: Bool) {
        guard on != settings.subfolders else { return }
        set { $0.subfolders = on }
        rebuildTrees()
        if scope.hasPrefix("duplicates:") { stopCopies() }
        if scope.hasPrefix("folder:") || scope.hasPrefix("duplicates:") { refresh(); scopeChanged.send() }
        lookForCopies()     // nothing when they are not shown
    }
    func setPictureSize(_ s: String) { set { $0.pictureSize = s } }
    func setAutoLook(_ on: Bool) {
        guard on != settings.autoLook else { return }
        set { $0.autoLook = on }
        watchFolders()
        if on { rescan() } else { rescanning?.cancel(); regular?.cancel() }
    }
    func setPanelWidth(_ w: Double) { set { $0.panelWidth = min(480, max(180, w.rounded())) } }
    func hides(_ section: String) -> Bool { settings.hiddenSections.contains(section) }
    func hideSection(_ name: String, _ hide: Bool) {
        guard hides(name) != hide else { return }
        set { if hide { $0.hiddenSections.append(name) } else { $0.hiddenSections.removeAll { $0 == name } } }
        rebuildTrees()
    }
    /// The two parts of the panel first, then single albums and folders. What is no longer there is left out.
    var hiddenRows: [(key: String, name: String, smart: Bool)] {
        let h = settings.hiddenSections
        return ["albums", "folders"].filter(h.contains).map { ($0, tr($0), false) } + h.compactMap { k in
            if k.hasPrefix("folder:") {
                let f = String(k.dropFirst(7))
                return roots.contains { $0 == f || isUnder(f, $0) } ? (k, Self.shownName(f), false) : nil
            }
            guard k.hasPrefix("album:"), let a = album(Int(k.dropFirst(6)) ?? 0) else { return nil }
            return (k, a.name, a.rule != nil)
        }
    }
    /// The library takes them up or lets them go. What was starred or in an album is only out of sight and comes back with them.
    func setCache(_ megabytes: Int) { guard megabytes != settings.cache else { return }; set { $0.cache = megabytes } }
    func setDrawings(_ on: Bool) { guard on != settings.drawings else { return }; set { $0.drawings = on }; rescan() }
    var kinds: Set<String> { Metadata.kinds(drawings: settings.drawings) }
    func setVideoApp(_ id: String) { set { $0.videoApp = id } }
    func setSlides(_ on: Bool) { set { $0.slides = on } }
    func setViewerFilm(_ on: Bool) { set { $0.viewerFilm = on } }
    func setGlass(_ g: Double) { let v = min(1, max(0, (g * 100).rounded() / 100)); set { $0.glass = abs(v - 0.6) < 0.025 ? 0.6 : v } }
    /// The same name replaces.
    func keepLook(_ name: String, _ look: Edits.Look) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        set { $0.looks.removeAll { $0.name == n }; $0.looks.append(.init(name: n, look: look)); $0.looks.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }
    func dropLook(_ name: String) { set { $0.looks.removeAll { $0.name == name } } }
    func setTheme(_ t: String) { set { $0.theme = t } }
    func setHighlight(_ c: String) { set { $0.highlight = c } }
    func setMap(_ on: Bool) { set { $0.map = on } }
    func setPaneWidth(_ w: Double) {
        guard w >= 1, w != input.width else { return }
        input.width = w
        if !film { relayout() }
    }

    // MARK: Trees of the left panel

    private func albumAndInside(_ id: Int) -> [Int] {
        var out = [id], i = 0
        while i < out.count { out += albums.filter { $0.parent == out[i] }.map(\.id); i += 1 }
        return out
    }
    func albumsInside(_ id: Int) -> Int { albumAndInside(id).count - 1 }
    func album(_ id: Int) -> Album? { albums.first { $0.id == id } }
    func albumName(_ id: Int) -> String { albums.first { $0.id == id }?.name ?? "" }

    private var folderCounts: [String: Int] = [:]       // of those with a star
    func rebuildTrees() {
        makeCopies()
        var alive: Set<Int> = [], newest: [String: Int] = [:]
        let folders0 = starredFolders.map { ("folder:" + $0, $0) }
        // A picture that cannot be read has nothing to show.
        func offer(_ key: String, _ i: Int) { guard all[i].readable else { return }; if let old = newest[key], (all[old].taken, all[old].id) >= (all[i].taken, all[i].id) { return }; newest[key] = i }
        var inFolder: [String: Int] = [:], stars = 0
        let away = guest.isEmpty ? 0 : guests.values.filter { !all[$0].missing && all[$0].folder == guest }.count
        if guestCount != away { guestCount = away }
        for (i, p) in all.enumerated() where inRoots[i] && !p.missing {
            alive.insert(p.id)
            if p.starred { stars += 1 }
            inFolder[p.folder, default: 0] += 1
            for (key, f) in folders0 where isUnder(p.path, f) { offer(key, i) }
        }
        if total != alive.count { total = alive.count }
        if starredCount != stars { starredCount = stars }

        var rows: [TreeRow] = [], tree: [TreeRow] = []
        func addAlbums(_ parent: Int, _ depth: Int, _ seen: Bool) {
            for a in albums where a.parent == parent {
                let inside = albumAndInside(a.id), key = "album:\(a.id)"
                var pictures: Set<Int>
                if a.rule != nil, let belongs = belongs(key) {
                    pictures = []
                    for (i, p) in all.enumerated() where inRoots[i] && !p.missing && belongs(i) { pictures.insert(p.id) }
                } else { pictures = inside.reduce(into: Set<Int>()) { $0.formUnion(inAlbum[$1] ?? []) }.intersection(alive) }
                if pictures.contains(a.cover) { newest[key] = byId[a.cover] }
                else if a.ownOrder, let first = order(of: a.id).first(where: { pictures.contains($0) && all[byId[$0]!].readable }) { newest[key] = byId[first] }
                else { for p in pictures { offer(key, byId[p]!) } }
                let open = !settings.flipped.contains(key)     // albums start open
                let row = TreeRow(key: key, album: a.id, name: a.name, count: pictures.count, depth: depth, kids: albums.contains { $0.parent == a.id && !hides("album:\($0.id)") }, open: open, smart: a.rule != nil, starred: a.starred)
                tree.append(row)
                let shown = seen && !hides(key)
                if shown { rows.append(row) }
                addAlbums(a.id, depth + 1, shown && open)
            }
        }
        addAlbums(0, 0, true)

        var folders: [TreeRow] = [], counts: [String: Int] = [:]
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
            for f in starredFolders { if let n = (settings.subfolders ? sum : inFolder)[f] { counts[f] = n } }
            func addFolders(_ f: String, _ depth: Int) {
                if hides("folder:" + f) { return }
                let inside = (kids[f] ?? []).filter { !hides("folder:" + $0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                let key = "folder:" + f, open = settings.flipped.contains(key)     // folders start closed
                folders.append(TreeRow(key: key, path: f, name: Self.shownName(f), count: (settings.subfolders ? sum : inFolder)[f] ?? 0, depth: depth, kids: !inside.isEmpty, open: open, starred: starredFolders.contains(f)))
                if open { for k in inside { addFolders(k, depth + 1) } }
            }
            addFolders(root, 0)
        }
        // Only real changes, so typing a name in the panel is not interrupted.
        if rows != albumRows { albumRows = rows }
        if tree != albumTree { albumTree = tree }
        if folders != folderRows { folderRows = folders }
        covers = newest.mapValues { all[$0].id }
        folderCounts = counts
        let before = cards
        makeCards()
        if cards != before { relayout() }
    }

    /// So that the row of an album is seen.
    func unfold(_ album: Int) {
        var up = self.album(album)?.parent ?? 0
        set { $0.hiddenSections.removeAll { $0 == "album:\(album)" } }
        while up != 0 { let key = "album:\(up)"; set { $0.flipped.remove(key); $0.hiddenSections.removeAll { $0 == key } }; up = self.album(up)?.parent ?? 0 }
        rebuildTrees()
    }
    func flip(_ key: String) {
        set { if $0.flipped.remove(key) == nil { $0.flipped.insert(key) } }
        rebuildTrees()
    }

    // MARK: Albums, stars

    /// Runs a change of the index; when it fails, says so and returns false, so memory and index stay alike.
    func write(_ work: (Store) throws -> Void) -> Bool {
        guard let store else { return false }
        do { try work(store); return true } catch { onError?("\(error)"); return false }
    }
    var onError: ((String) -> Void)?

    func albumsEdited() {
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
        for a in gone { inAlbum[a] = nil; ownOrder[a] = nil }
        set { $0.hiddenSections.removeAll { k in gone.contains { k == "album:\($0)" } } }
        let wasShown = gone.contains(scopeAlbum)
        albumsEdited()
        if wasShown { scope = "all" }
    }

    /// nil = the selected pictures.
    /// What is not in the library has no stars and albums.
    private func chosen(_ index: Int?) -> Set<Int> { (index.map { picture($0).map { [$0.id] } ?? [] } ?? selection).filter { $0 > 0 } }

    func addToAlbum(_ album: Int, _ index: Int? = nil) { addToAlbum(album, ids: chosen(index)) }
    func addToAlbum(_ album: Int, ids: Set<Int>) {
        guard !ids.isEmpty, let a = self.album(album), a.rule == nil, write({ try $0.setInAlbum(album, ids, true) }) else { return }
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
        if scope == "starred" || album(scopeAlbum)?.rule != nil { refresh() } else { layoutChanged.send() }
        rebuildTrees()
        exportAlbums()
    }
    /// Of an album or a folder, by its key.
    func isStarred(_ key: String) -> Bool { key.hasPrefix("folder:") ? starredFolders.contains(String(key.dropFirst(7))) : album(Int(key.dropFirst(6)) ?? 0)?.starred ?? false }
    func starPlace(_ key: String) {
        let on = !isStarred(key)
        if key.hasPrefix("folder:") {
            let f = String(key.dropFirst(7))
            guard write({ try $0.setFolderStarred(f, on) }) else { return }
            if on { starredFolders.insert(f) } else { starredFolders.remove(f) }
            rebuildTrees()
            exportAlbums()
        } else if write({ try $0.setAlbumStarred(Int(key.dropFirst(6)) ?? 0, on) }) { albumsEdited() }
    }
    func setCover(_ album: Int, _ index: Int?) {
        let id = index.flatMap { picture($0)?.id } ?? 0
        if id >= 0, write({ try $0.setCover(album, id) }) { albumsEdited() }
    }

    // MARK: Smart albums

    /// What is searched for now, as a rule.
    var currentRule: Rule { Rule(filter: filter, search: search.trimmingCharacters(in: .whitespaces), within: scope == "albums" || scope == "opened" || cardShown || copiesShown ? "all" : scope) }
    var canSaveRule: Bool { limits.wrong.isEmpty && scope != "opened" && !cardShown && !copiesShown && (limits.active > 0 || !currentRule.search.isEmpty) }
    @discardableResult func createSmartAlbum(_ name: String, _ rule: Rule) -> Int {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var id = 0
        guard !n.isEmpty, write({ id = try $0.addAlbum(n, parent: 0); try $0.setRule(id, rule) }) else { return 0 }
        albumsEdited()
        return id
    }
    func setRule(_ album: Int, _ rule: Rule) {
        guard let old = self.album(album)?.rule else { return }
        // An album cannot search in itself, also not through others.
        var rule = rule, at = rule.within, seen: Set<String> = []
        while at.hasPrefix("album:"), seen.insert(at).inserted, at != "album:\(album)" { at = self.album(Int(at.dropFirst(6)) ?? 0)?.rule?.within ?? "" }
        if at.hasPrefix("album:") { rule.within = old.within }
        guard write({ try $0.setRule(album, rule) }) else { return }
        albumsEdited()
        refresh()
    }
    /// Shows a place without a search. Used after a search became an album.
    func show(_ place: String) { search = ""; filter = Filter(); scope = place }

    // MARK: Own order of an album

    var inOwnOrder: Bool { scopeAlbum != 0 && album(scopeAlbum)?.ownOrder == true }
    var shownGroup: Grouping { inOwnOrder || copiesShown ? .none : group }     // dates would tear the order apart
    private func order(of album: Int) -> [Int] {
        if let o = ownOrder[album] { return o }
        let o = (try? store?.order(of: album)) ?? []
        ownOrder[album] = o
        return o
    }
    /// The first time it starts from the order that is seen. Later it brings the last own order back.
    func setOwnOrder(_ on: Bool) {
        let a = scopeAlbum
        guard a != 0, on != inOwnOrder else { return }
        if on && order(of: a).isEmpty { saveOrder(a, wholeOrder()) } else if write({ try $0.setOwnOrder(a, on) }) { albumsEdited() }
        order(); relayout(); scopeChanged.send()
    }
    private func saveOrder(_ album: Int, _ ids: [Int]) {
        guard write({ try $0.setOrder(album, ids) }) else { return }
        ownOrder[album] = ids
        albumsEdited()
    }
    /// The whole album in the order that is on, also what a search hides now.
    private func wholeOrder() -> [Int] {
        let (kept, belongs) = (shown, belongs(scope))
        shown = all.indices.filter { inRoots[$0] && !all[$0].missing && belongs?($0) ?? true }
        order()
        let ids = shown.map { all[$0].id }
        shown = kept
        place = Dictionary(uniqueKeysWithValues: shown.enumerated().map { (all[$1].id, $0) })
        // Pictures that are away now, in the Trash or on a disk that is not connected, keep their place behind the one before them.
        var behind: [Int: [Int]] = [:], last = 0
        for id in order(of: scopeAlbum) {
            guard let i = byId[id] else { continue }
            if inRoots[i] && !all[i].missing { last = id } else { behind[last, default: []].append(id) }
        }
        return behind.isEmpty ? ids : (behind[0] ?? []) + ids.flatMap { [$0] + (behind[$0] ?? []) }
    }
    /// Puts pictures of the shown album before the one at `index`, or after it. Turns its own order on.
    func move(_ ids: Set<Int>, to index: Int, after: Bool) {
        guard scopeAlbum != 0, let target = picture(index)?.id else { return }
        let whole = wholeOrder(), moved = whole.filter(ids.contains)
        guard !moved.isEmpty else { return }
        // A target that moves too stands for the nearest one that stays.
        var at = whole.firstIndex(of: target)! + (after ? 1 : 0)
        at -= whole[..<at].count(where: ids.contains)
        var rest = whole.filter { !ids.contains($0) }
        rest.insert(contentsOf: moved, at: at)
        if rest == whole && inOwnOrder { return }
        saveOrder(scopeAlbum, rest)
        order()
        relayout()
    }

    // MARK: The start

    func setStart(_ s: String) { set { $0.start = s } }
    /// Called once, before a picture from the system is opened.
    func goToStart() {
        let to = settings.start == "last" ? settings.last : settings.start
        guard to != "all", problem.isEmpty else { return }
        if to.hasPrefix("album:") {
            // An album that was open last and is deleted now needs no words.
            if album(Int(to.dropFirst(6)) ?? 0) == nil { if settings.start != "last" { onNews?(.failed(tr("The album chosen to show at launch no longer exists"))) }; return }
        } else if to.hasPrefix("folder:") {
            let f = String(to.dropFirst(7)), name = (f as NSString).lastPathComponent
            guard roots.contains(where: { f == $0 || isUnder(f, $0) }) else { if settings.start != "last" { onNews?(.failed(tr("%1 is not in the library any more", name))) }; return }
            // A disk that does not answer must not hold the window back.
            Thread.detachNewThread { [weak self] in
                if FileManager.default.fileExists(atPath: f) { return }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, self.scope == to else { return }
                    let last = self.settings.last
                    self.scope = "all"
                    self.set { $0.last = last }     // its disk may be back at the next start
                    self.onNews?(.failed(tr("%1 is not connected", name)))
                } }
            }
        } else if to != "starred" && to != "albums" { return }
        scope = to
    }

    /// The index can be rebuilt from the files, the albums cannot. So they are also kept as readable text.
    private func exportAlbums() {
        guard problem.isEmpty else { return }
        func paths(_ ids: [Int]) -> [String] { ids.compactMap { id in byId[id].map { all[$0].path } } }
        func tree(_ parent: Int) -> [[String: Any]] {
            albums.filter { $0.parent == parent }.map { a in
                var out: [String: Any] = ["name": a.name, "pictures": paths(Array(inAlbum[a.id] ?? [])).sorted(), "albums": tree(a.id)]
                if a.starred { out["starred"] = true }
                if let c = byId[a.cover] { out["cover"] = all[c].path }
                if a.ownOrder { out["order"] = paths(order(of: a.id)) }
                if let r = a.rule, let d = try? JSONEncoder().encode(r), let o = try? JSONSerialization.jsonObject(with: d) { out["rule"] = o }
                return out
            }
        }
        if let d = try? JSONSerialization.data(withJSONObject: ["version": 1, "albums": tree(0), "starredFolders": starredFolders.sorted(), "starredPictures": all.filter { $0.starred && $0.id > 0 }.map(\.path).sorted()] as [String: Any], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            let text = data.appendingPathComponent("albums.json"), fm = FileManager.default
            // The first change of a day leaves the last state of the day before beside it, ten of them.
            if let old = (try? fm.attributesOfItem(atPath: text.path))?[.modificationDate] as? Date, !Calendar.current.isDateInToday(old) {
                let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
                try? fm.copyItem(at: text, to: data.appendingPathComponent("albums-\(f.string(from: old)).json"))
                let kept = ((try? fm.contentsOfDirectory(atPath: data.path)) ?? []).filter { $0.hasPrefix("albums-20") && $0.hasSuffix(".json") }.sorted()
                for k in kept.dropLast(10) { try? fm.removeItem(at: data.appendingPathComponent(k)) }
            }
            try? d.write(to: text, options: .atomic)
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
    func addToSelection(_ paths: [String]) {
        let ids = paths.compactMap { guests[$0] }.map { all[$0].id }.filter { place[$0] != nil }
        if !ids.isEmpty { selection.formUnion(ids) }
    }
    func selectAll() { selection = Set(place.keys) }
    func clearSelection() { if !selection.isEmpty { selection = [] } }

    // MARK: Folders

    private func rootsChanged() {
        haystack = all.map(searchText)
        inRoots = all.enumerated().map { i, p in p.id > 0 && !twinRows.contains(i) && roots.contains { isUnder(p.path, $0) } }
        watchFolders()
        refresh()
        rebuildTrees()
    }
    private func watchFolders() { watch = settings.autoLook ? FolderWatch(roots) { [weak self] folders in Task { @MainActor in
        guard let self else { return }
        // nil: the system lost count, or gives a path that is not in the library, as with a folder reached through a link
        if let folders, folders.allSatisfy({ f in self.roots.contains { $0 == f || isUnder(f, $0) } }) { self.changed.formUnion(folders) } else { self.lookAtAll = true }
        self.rescanSoon()
    } } : nil }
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
    private var lookAtAll = false
    private func rescanSoon() {
        rescanning?.cancel()
        rescanning = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            if self.lookAtAll { self.lookAtAll = false; self.rescan() } else { self.lookAtChanges() }
        }
    }
    func addFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else { return }
        if !roots.contains(path) {
            guard write({ try $0.setRoot(path, true); roots = try $0.roots() }) else { return }
            rootsChanged()
            hideSection("folders", false)
            hideSection("folder:" + path, false)
        }
        rescan()
    }
    func removeFolder(_ path: String) {
        guard write({ try $0.setRoot(path, false); roots = try $0.roots() }) else { return }
        rootsChanged()
        let folder = String(scope.dropFirst(7))
        if scope.hasPrefix("folder:"), folder == path || isUnder(folder, path) { scope = "all" }
    }

    // MARK: A new name for a folder

    /// Pictures whose files have another path now, for the small ones on the disk. Called outside of the main thread.
    struct Moved: Sendable { let was: Picture, path: String }
    var onMoved: (@Sendable ([Moved]) -> Void)?
    var renaming: (from: String, to: String)?

    private static func goodName(_ n: String) -> Bool {
        // A scan leaves these out. A name as "Trip.app" makes a package of a folder.
        !n.hasPrefix(".") && !n.contains { "/:\0".contains($0) } && !Scan.never.contains(n) && !n.hasSuffix(".photoslibrary")
            && !((n as NSString).pathExtension.isEmpty == false && UTType(filenameExtension: (n as NSString).pathExtension, conformingTo: .directory)?.conforms(to: .package) == true)
    }
    /// nil when it worked. "there" when something has that name. Never writes over anything, also not over an empty folder.
    nonisolated private static func moveOnDisk(_ from: String, _ to: String) -> String? {
        var x = stat(), y = stat()
        func same() -> Bool { lstat(from, &x) == 0 && lstat(to, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino }     // only capitals differ
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return nil }
        var e = errno
        if e == EEXIST && !same() { return "there" }
        if e != EEXIST && e != ENOTSUP && e != EINVAL { return String(cString: strerror(e)) }
        if lstat(to, &y) == 0 && !same() { return "there" }
        if Darwin.rename(from, to) == 0 { return nil }
        e = errno
        return String(cString: strerror(e))
    }
    /// So that the row of the folder is seen.
    func unfoldFolder(_ path: String) {
        guard let root = roots.first(where: { $0 == path || isUnder(path, $0) }) else { return }
        var up = path, open: Set<String> = [], all: Set<String> = ["folder:" + path]
        while up != root { up = (up as NSString).deletingLastPathComponent; open.insert("folder:" + up); all.insert("folder:" + up) }
        set { $0.flipped.formUnion(open); $0.hiddenSections.removeAll { all.contains($0) } }
        rebuildTrees()
    }
    /// The folder itself on the disk. Stars, albums and small pictures stay.
    func renameFolder(_ path: String, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), old = (path as NSString).lastPathComponent
        guard !n.isEmpty, renaming == nil, !n.utf8.elementsEqual(old.utf8), roots.contains(where: { $0 == path || isUnder(path, $0) }) else { return }
        guard path != "/", Self.goodName(n) else { onNews?(.failed(tr("A folder cannot be named “%1”", n))); return }
        let up = (path as NSString).deletingLastPathComponent
        beginMove(path, up.hasSuffix("/") ? up + n : up + "/" + n, elsewhere: false)
    }
    /// A folder of the library that is somewhere else now, as on a disk with another name. Nothing on the disk is touched.
    func relocateFolder(_ path: String, _ url: URL) {
        let to = url.standardizedFileURL.path
        var dir: ObjCBool = false
        guard roots.contains(path), renaming == nil, to != path, FileManager.default.fileExists(atPath: to, isDirectory: &dir), dir.boolValue else { return }
        guard !isUnder(to, path), !isUnder(path, to) else { onNews?(.failed(tr("The new place cannot be inside the old one or around it"))); return }
        beginMove(path, to, elsewhere: true)
    }
    private var elsewhere = false       // the folder was moved by somebody else, only the library follows
    private func beginMove(_ from: String, _ to: String, elsewhere: Bool) {
        guard !moving else { onNews?(.failed(tr("Files are being moved. Try again in a moment."))); return }
        renaming = (from, to)
        self.elsewhere = elsewhere
        // What a scan already found comes with the old paths, so the scan ends first.
        if let scan { again = again || whole; scan.stop = true } else { startRename() }
    }
    private func startRename() {
        guard let (from, to) = renaming else { return }
        stopCopies()
        let elsewhere = elsewhere
        guard elsewhere || write({ try $0.startMove(from, to) }) else { renaming = nil; if again { again = false; rescan() }; return }
        soon?.cancel(); soon = nil
        if guest == from || isUnder(guest, from) { guestTurn += 1 }
        let files = all.filter { isUnder($0.path, from) }.map { Moved(was: $0, path: to + $0.path.dropFirst(from.count)) }, tell = onMoved
        Thread.detachNewThread { [weak self] in
            // One picture of the same size at its place tells the right folder from a wrong one.
            let known = !elsewhere || files.isEmpty || files.contains { var s = stat(); return stat($0.path, &s) == 0 && s.st_mode & S_IFMT == S_IFREG && Int(s.st_size) == $0.was.bytes }
            let problem = elsewhere ? (known ? nil : "other") : Self.moveOnDisk(from, to)
            if problem == nil { tell?(files) }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finishRename(from, to, problem) } }
        }
    }
    private func finishRename(_ from: String, _ to: String, _ problem: String?) {
        renaming = nil
        let elsewhere = elsewhere
        self.elsewhere = false
        let name = (to as NSString).lastPathComponent
        var done = false
        if elsewhere, problem != nil {
            onNews?(.failed(tr("None of the pictures of “%1” are in that folder", (from as NSString).lastPathComponent)))
        } else if let problem {
            try? store?.forgetMove(from)
            onNews?(.failed(problem == "there" ? tr("“%1” is already there", name) : tr("The folder could not be renamed") + ": " + problem))
        } else if !write({ try $0.moveFolder(from, to) }) {
            if !elsewhere, Self.moveOnDisk(to, from) == nil { try? store?.forgetMove(from) }     // else the next start puts it right
        } else {
            done = true
            followRename(from, to)
            reload { isUnder($0, from) ? to + $0.dropFirst(from.count) : $0 }
            onNews?(elsewhere ? .relocated(to) : .renamed(name))
        }
        if again { again = false; rescan() } else { start([done ? to : from], whole: false, quiet: true) }
    }
    /// What is remembered beside the index.
    private func followRename(_ from: String, _ to: String) {
        func moved(_ p: String) -> String { p == from || isUnder(p, from) ? to + p.dropFirst(from.count) : p }
        func place(_ k: String) -> String { k.hasPrefix("folder:") ? "folder:" + moved(String(k.dropFirst(7))) : k.hasPrefix("duplicates:") ? "duplicates:" + moved(String(k.dropFirst(11))) : k }
        set { $0.flipped = Set($0.flipped.map(place)); $0.hiddenSections = $0.hiddenSections.map(place); $0.start = place($0.start); $0.last = place($0.last); $0.quietCopies = $0.quietCopies.map { $0.hasPrefix("=") ? "=" + moved(String($0.dropFirst())) : moved($0) } }
        if !guest.isEmpty { guest = moved(guest) }
        for i in undoing.indices { for k in undoing[i].indices { undoing[i][k].path = moved(undoing[i][k].path); undoing[i][k].keep = moved(undoing[i][k].keep) } }
        for i in refused.indices { refused[i].path = moved(refused[i].path); refused[i].keep = moved(refused[i].keep) }
        following = place(following ?? scope)
    }
    private var following: String?
    /// Reads the index again and keeps the guests and what is selected.
    func reload(_ moved: (String) -> String) {
        let guests = all.filter { $0.id < 0 }, seen = Dictionary(all.filter { $0.seen != 0 }.map { ($0.id, $0.seen) }, uniquingKeysWith: { a, _ in a })
        do { try read() } catch { onError?("\(error)"); return }
        for i in all.indices { all[i].seen = seen[all[i].id] ?? 0 }
        sortRows()
        self.guests = [:]
        for var p in guests {
            p.path = moved(p.path)
            self.guests[p.path] = all.count
            byId[p.id] = all.count
            all.append(p)
        }
        let kept = selection.filter { byId[$0] != nil }     // some rows became one
        rootsChanged()
        if let f = following, f != scope { scope = f }
        if kept != selection { selection = kept }
        following = nil
        exportAlbums()
    }

    /// Files that went away and came up under another path: moved or renamed by another program. They are known by size and time.
    private func followMoves(_ gone: (String) -> Bool) -> Int {
        struct Key: Hashable { let modified: Int, bytes: Int }
        guard !young.isEmpty else { return 0 }
        var lost: [Key: [Int]] = [:], found: [Key: [Int]] = [:]
        for (i, p) in all.enumerated() where !p.missing && p.modified != 0 && p.bytes != 0 && young[p.id] != nil { found[Key(modified: p.modified, bytes: p.bytes), default: []].append(i) }
        if found.isEmpty { return 0 }
        for (i, p) in all.enumerated() where p.id > 0 && p.missing && !twinRows.contains(i) { let k = Key(modified: p.modified, bytes: p.bytes); if found[k] != nil { lost[k, default: []].append(i) } }
        var pairs: [(Int, Int)] = []
        // Two files that were there at the same time are two pictures.
        func apart(_ a: Int, _ b: Int) -> Bool { all[a].seen < young[all[b].id]!.scan }
        for (k, a) in lost {
            var b = found[k]!, left: [Int] = []
            // Several with the same size and time: the name decides, and when it does not, nothing is guessed.
            for i in a {
                let named = b.filter { all[$0].name == all[i].name && apart(i, $0) }
                if named.count == 1, a.count(where: { all[$0].name == all[i].name }) == 1 { pairs.append((i, named[0])); b.removeAll { $0 == named[0] } } else { left.append(i) }
            }
            guard left.count == 1 else { continue }
            // Under another name only what came just now: raw pictures of one series can have the same size and time.
            b.removeAll { !apart(left[0], $0) || young[all[$0].id]!.when.timeIntervalSinceNow < -300 }
            if b.count == 1, all[left[0]].kind == all[b[0]].kind, all[left[0]].taken == all[b[0]].taken { pairs.append((left[0], b[0])) }
        }
        if pairs.isEmpty { return 0 }

        // A folder that moved as a whole takes its star, its place in the panel and the rules of smart albums along.
        func up(_ f: String) -> String { (f as NSString).deletingLastPathComponent }
        var folders: [String: Set<String>] = [:]
        for (a, b) in pairs {
            var from = all[a].folder, to = all[b].folder
            while from != to, gone(from) {
                folders[from, default: []].insert(to)
                if (from as NSString).lastPathComponent != (to as NSString).lastPathComponent || up(from) == from || up(to) == to { break }
                from = up(from); to = up(to)
            }
        }
        var old: Set<String> = []       // folders that had pictures before
        for p in all where p.id > 0 && young[p.id] == nil { var f = p.folder; while old.insert(f).inserted { f = up(f) } }
        var moved: [(String, String)] = []
        for f in folders.keys.sorted(by: { $0.utf8.count < $1.utf8.count }) {
            guard let to = folders[f]!.first, folders[f]!.count == 1, !old.contains(to), !moved.contains(where: { isUnder(f, $0.0) }) else { continue }
            moved.append((f, to))
        }
        let files = pairs.map { Moved(was: all[$0], path: all[$1].path) }, tell = onMoved
        do { try store?.movePictures(pairs.map { (all[$0].id, all[$1]) }) } catch { return 0 }     // the next scan finds the same again
        for (f, t) in moved { if (try? store?.moveFolder(f, t)) != nil { followRename(f, t) } }
        if let tell { Thread.detachNewThread { tell(files) } }
        reload { $0 }
        scopeChanged.send()
        return pairs.count
    }
    private var young: [Int: (scan: Int, when: Date)] = [:]     // pictures that came since the start
    private var serial = 0                   // of the scan
    private var changed: Set<String> = []    // folders that the system told of
    private(set) var listed = 0              // folders that the last scan read, for the tests
    /// Only the folders that the system told of. What is inside of them is read when it was not there before.
    private func lookAtChanges() {
        guard scan == nil, renaming == nil else { return }      // looked at when that is done
        let folders = changed.filter { f in roots.contains { $0 == f || isUnder(f, $0) } }
        changed = []
        if !folders.isEmpty { start(Array(folders), whole: false, quiet: true, changes: true) }
    }

    func rescan() {
        guard scan == nil, renaming == nil else { again = true; return }
        changed = []
        if !roots.isEmpty { start(roots, whole: true) }
    }
    /// Only this folder and what is inside. Tells how many new pictures it found.
    func scanFolder(_ path: String) {
        guard roots.contains(where: { $0 == path || isUnder(path, $0) }) else { return }
        if renaming != nil { return }     // all is read after it
        if scan == nil { start([path], whole: false) } else if !toScan.contains(path) { toScan.append(path) }
    }
    private var triedAgain = false      // pictures that could not be read, once in a run
    private var toScan: [String] = [], fresh = 0, whole = true      // folders that wait for the scan that runs; pictures that this scan brought
    private var quiet = false       // nobody asked for the scan, so its result needs no words
    private func start(_ folders: [String], whole: Bool, quiet: Bool = false, changes: Bool = false) {
        guard store != nil else { return }
        self.quiet = quiet
        var had: Set<String> = []       // folders inside that are known and need no look
        if changes { for p in all where p.id > 0 && !p.missing { var f = p.folder; while had.insert(f).inserted { f = (f as NSString).deletingLastPathComponent } } }
        self.whole = whole
        fresh = 0
        let s = Scan(roots: folders, known: Dictionary(byPath.map { (all[$1].path, Scan.Known(id: all[$1].id, modified: all[$1].modified, bytes: all[$1].bytes, created: all[$1].created, read: all[$1].readable, edited: all[$1].edited)) }, uniquingKeysWith: { a, _ in a }),
                     again: whole ? !triedAgain : !changes, had: had, kinds: kinds, reader: reader)
        if whole { triedAgain = true }
        scan = s
        serial += 1
        if whole { scanStart = Date() }     // one folder says nothing about the time that all take
        scanning = true
        scanned = 0
        readingNew = false
        Thread.detachNewThread { [weak self] in
            let result = s.run(begun: { DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.scan === s { self.readingNew = true } } } }) { batch in DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(batch) } } }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(s, result) } }
        }
    }
    func stop() { scan?.stop = true; cardStop?.stop(); importStop?.stop(); saving?.cancel(); saveSettings() }

    // MARK: A picture opened from the system

    /// What the window has to tell or to show.
    enum News: Equatable { case opened(Int), trashed(Int, Bool), cannotTrash(Int, String), deleted(Int), restored(Int?, Int), failed(String), renamed(String), relocated(String), scanned(String, Int, Bool), worked(String, Int, Bool) }
    var onNews: ((News) -> Void)?

    /// A folder opened from the system: its pictures can be seen, but they are not in the library. They have negative ids.
    @Published private(set) var guest = ""
    @Published private(set) var guestCount = 0
    private var guests: [String: Int] = [:]      // by path, positions in `all`
    private var lastGuest = 0, guestTurn = 0

    /// In a folder of the library the picture is shown there. Any other folder is only looked at: nothing of it is written down.
    func open(_ url: URL) {
        let path = url.standardizedFileURL.path, name = url.lastPathComponent
        guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: Scan.keys), v.isDirectory == true || v.isRegularFile == true else { onNews?(.failed(tr("%1 is not there", name))); return }
        if v.isDirectory == true { addFolder(url); return }
        var new = Scan.fresh(path, v)
        new.edited = Edits.stamp(path)
        let p = Metadata.read(new, with: reader), folder = p.folder
        guard p.readable || Metadata.kinds(drawings: true).contains(url.pathExtension.lowercased()) else { onNews?(.failed(tr("%1 is not a picture this app can read", name))); return }
        search = ""
        filter = Filter()
        // A scan leaves some folders out.
        var root = roots.first { r in isUnder(path, r) && !path.dropFirst(r.count).split(separator: "/").contains { $0.hasPrefix(".") || Scan.never.contains(String($0)) || $0.hasSuffix(".photoslibrary") } }
        // Also what it reaches only through a link or inside a package, and names it does not know: it would call the picture gone.
        if let r = root {
            var up = path, plain = kinds.contains(url.pathExtension.lowercased())
            while plain, isUnder(up, r) {
                let v = try? URL(fileURLWithPath: up).resourceValues(forKeys: [.isSymbolicLinkKey, .isPackageKey])
                if v?.isSymbolicLink == true || v?.isPackage == true { plain = false }
                up = (up as NSString).deletingLastPathComponent
            }
            if !plain { root = nil }
        }
        if root != nil {
            if let i = byPath[path], !all[i].missing, all[i].modified == p.modified, all[i].edited == p.edited, all[i].readable || !p.readable {} else { take([p]) }
            if byPath[path].map({ all[$0].missing }) ?? true { root = nil }       // the index could not be written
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
    func takeGuests(_ found: [Picture]) {
        for var p in found {
            if let i = guests[p.path] {
                p.id = all[i].id
                all[i] = p
                haystack[i] = searchText(p)
            } else {
                lastGuest -= 1
                p.id = lastGuest
                guests[p.path] = all.count
                byId[p.id] = all.count
                all.append(p)
                haystack.append(searchText(p))
                inRoots.append(false)
            }
        }
    }
    /// The other pictures of the folder, without those in its subfolders.
    private func readGuests() {
        guestTurn += 1
        let turn = guestTurn, folder = guest, reader = reader, kinds = kinds
        let known = guests.values.filter { !all[$0].missing }.reduce(into: [String: [Int]]()) { $0[all[$1].path] = [all[$1].modified, all[$1].bytes, all[$1].edited] }
        Thread.detachNewThread { [weak self] in
            let found = Scan.inside(folder, kinds), seen = Set(found.map(\.path)), new = found.filter { known[$0.path] != [$0.modified, $0.bytes, $0.edited] }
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
                    let gone = last ? self.guests.values.map { self.all[$0] }.filter { !$0.missing && $0.folder == folder && !seen.contains($0.path) && kinds.contains(($0.path as NSString).pathExtension.lowercased()) }.map(\.id) : []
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

    struct Gone: Sendable { var id: Int, path: String, bin = "", side = "", made = "", heir = 0, keep = "", given: Store.Given? = nil }        // side: its edits; made: what took its place; heir and keep: of the same file that stays
    private var undoing: [[Gone]] = [], refused: [Gone] = []
    private(set) var moving = false
    private(set) var busy: Set<String> = []      // files on their way
    private var queue: [([Gone], Bool)] = []      // and those that wait for it
    private func goOn() {
        guard !moving else { return }
        if queue.isEmpty { lookForCopies(); return }
        let (files, forever) = queue.removeFirst()
        busy.subtract(files.map(\.path))
        remove(files, forever: forever)
    }
    private var touched: Set<String> = []        // deleted or brought back while a scan runs, which does not know it
    var canUndo: Bool { !undoing.isEmpty }

    // Used in LibraryImport.swift
    @Published var devices: [Device] = []
    @Published var card: Source?
    @Published var importing: Import.Progress?
    var onImported: ((Report) -> Void)?
    var cardTurn = 0, cardStop: CopyStop?, importStop: CopyStop?

    // Used in LibraryEdits.swift
    @Published var copiedLook: Edits.Look?
    @Published var work: Work?
    var workStop: CopyStop?, waitingWork = 0
    let workQueue = DispatchQueue(label: "work", qos: .userInitiated)
    func rowOf(_ path: String) -> Picture? { byPath[path].map { all[$0] } }
    func keepForUndo(_ files: [Gone]) { undoing.append(files.filter { !$0.bin.isEmpty }) }
    func dropGuests(under folder: String) {
        let ids = guests.filter { isUnder($0.key, folder) }.map { all[$0.value].id }
        if !ids.isEmpty { setMissing(ids, true) }
    }
    func hideGuest(_ id: Int) { setMissing([id], true) }
    /// The originals of what was replaced are back under their names.
    private func unmake(_ files: [Gone]) {
        let made = files.filter { !$0.made.isEmpty }
        guard !made.isEmpty else { return }
        let rows = made.compactMap { g -> Picture? in
            guard let v = try? URL(fileURLWithPath: g.path).resourceValues(forKeys: Scan.keys) else { return nil }
            var p = Scan.fresh(g.path, v)
            p.edited = Edits.stamp(g.path)
            return Metadata.read(p, with: reader)
        }
        let moved = made.filter { $0.made != $0.path && $0.id > 0 }
        if !moved.isEmpty { follow(moved.map { g in (g.id, Picture(id: -1, path: g.path, created: rows.first { $0.path == g.path }?.created ?? 0)) }, rows) } else { update(rows) }
        let guests = made.filter { $0.id < 0 && $0.made != $0.path }.compactMap { self.guests[$0.made] }.map { all[$0].id }
        if !guests.isEmpty { setMissing(guests, true) }
    }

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
    func trash(_ index: Int? = nil) {
        if refusesCard() { return }
        if copiesShown { removeCopies(Set(pictures(index).map(\.id))); return }        // the last one of the same files never goes from here
        remove(pictures(index).map { Gone(id: $0.id, path: $0.path) }, forever: false)
    }
    /// Those that `cannotTrash` told of.
    func deleteForever() { let r = refused; refused = []; remove(r, forever: true) }

    func remove(_ files: [Gone], forever: Bool) {
        let files = files.filter { !busy.contains($0.path) }
        guard !files.isEmpty else { return }
        if renaming != nil { onNews?(.failed(tr("Files are being moved. Try again in a moment."))); return }
        busy.formUnion(files.map(\.path))
        if moving { queue.append((files, forever)); return }
        moving = true
        let compared = files.contains { $0.heir != 0 }
        if compared { comparing = true }
        Thread.detachNewThread { [weak self] in
            let fm = FileManager.default
            var gone: [Gone] = [], kept: [Gone] = [], vanished: [Gone] = [], unsure: [Gone] = [], problem = ""
            for var g in files {
                // Read once more, byte by byte: a sum from the index says nothing about what is on the disk now.
                if g.heir != 0 && !Copies.certain(g.path, g.keep) { unsure.append(g); continue }
                do {
                    let url = URL(fileURLWithPath: g.path)
                    if forever { try fm.removeItem(at: url); try? fm.removeItem(atPath: Edits.file(g.path)) } else {
                        (g.bin, g.side) = try Making.trash(g.path)
                        // The other one went with it, so they were one file after all: back at once.
                        if g.heir != 0, !g.bin.isEmpty, !fm.fileExists(atPath: g.keep), (try? fm.moveItem(atPath: g.bin, toPath: g.path)) != nil { if !g.side.isEmpty { try? fm.moveItem(atPath: g.side, toPath: Edits.file(g.path)) }; unsure.append(g); continue }
                    }
                    gone.append(g)
                } catch {
                    var dir: ObjCBool = false
                    let there = fm.fileExists(atPath: g.path)
                    // Somebody else took it away. When its folder does not answer either, nobody knows, and the picture stays.
                    if !there && fm.fileExists(atPath: (g.path as NSString).deletingLastPathComponent, isDirectory: &dir) && dir.boolValue { vanished.append(g) }
                    else if !forever && (error as? CocoaError)?.code == .featureUnsupported { kept.append(g) }
                    else { problem = error.localizedDescription }
                }
            }
            let (went, left, lost, doubt, text) = (gone, kept, vanished, unsure, problem)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.moving = false
                if self.comparing { self.comparing = false }
                self.busy.subtract(files.map(\.path))
                var out = went
                if compared { self.give(&out, back: false) }
                if !(out + lost).isEmpty { self.setMissing((out + lost).map(\.id), true) }
                let back = out.filter { !$0.bin.isEmpty }
                if !back.isEmpty { self.undoing.append(back) }
                if !out.isEmpty { self.onNews?(forever ? .deleted(out.count) : .trashed(out.count, !back.isEmpty)) }
                if !text.isEmpty { self.onNews?(.failed(text)) }
                if let d = doubt.first {
                    self.onNews?(.failed(doubt.count == 1 ? tr("%1 stays, because its copy could not be confirmed", (d.path as NSString).lastPathComponent) : trn("%n pictures stay, because their copies could not be confirmed", doubt.count)))
                }
                if let first = left.first { self.refused = left; self.onNews?(.cannotTrash(left.count, (first.path as NSString).lastPathComponent)) }
                self.goOn()
            } }
        }
    }
    /// Brings the last ones back from the Trash.
    func undo() {
        guard !moving, waitingWork == 0, renaming == nil, let files = undoing.popLast() else { return }
        moving = true
        Thread.detachNewThread { [weak self] in
            var back: [Gone] = [], lost = ""
            for g in files {
                // moveItem never writes over another file
                do {
                    if !g.made.isEmpty { _ = try Making.trash(g.made) }
                    try FileManager.default.moveItem(atPath: g.bin, toPath: g.path)
                    if !g.side.isEmpty { try? FileManager.default.moveItem(atPath: g.side, toPath: Edits.file(g.path)) }
                    back.append(g)
                } catch { lost = (g.path as NSString).lastPathComponent }
            }
            let (came, name) = (back, lost)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.moving = false
                let ids = came.map(\.id)
                var files = came
                self.give(&files, back: true)
                self.unmake(came)
                if !ids.isEmpty { self.setMissing(ids, false); self.onNews?(.restored(ids.compactMap { self.index(of: $0) }.min(), ids.count)) }
                if !name.isEmpty { self.onNews?(.failed(tr("%1 could not be restored. Look for it in the Trash.", name))) }
                self.goOn()
            } }
        }
    }

    func take(_ found: [Picture]) {
        var batch = found
        // Unicode has two ways to write "č". SQLite takes them for two names and Swift for one: the picture keeps its row, and with it star and albums.
        for p in batch {
            guard let i = byPath[p.path], !all[i].path.utf8.elementsEqual(p.path.utf8) else { continue }
            let id = all[i].id
            guard (try? store?.rename(id, p.path)) != nil else { continue }     // both are there: the first one is shown
            all[i].path = p.path
        }
        batch.removeAll { p in byPath[p.path].map { !all[$0].path.utf8.elementsEqual(p.path.utf8) } ?? false }
        if batch.isEmpty { return }
        guard writeBatch(&batch) else { scan?.stop = true; return }
        for var p in batch {
            p.seen = serial
            if let i = byPath[p.path] {
                all[i] = p
                byId[p.id] = i
                haystack[i] = searchText(p)
            } else {
                byPath[p.path] = all.count
                byId[p.id] = all.count
                young[p.id] = (serial, Date())
                all.append(p)
                haystack.append(searchText(p))
                inRoots.append(roots.contains { isUnder(p.path, $0) })
                fresh += 1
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

    /// A scan that cannot write says so once, not for each batch and each scan after it.
    private var told = ""
    private func writeBatch(_ batch: inout [Picture]) -> Bool {
        do { try store?.save(&batch); told = ""; return store != nil } catch {
            if "\(error)" != told { told = "\(error)"; onError?(told) }
            return false
        }
    }

    private func finish(_ s: Scan, _ result: Scan.Result) {
        if !s.stop {
            var gone: [Int] = [], back: [Int] = [], states: [String: Int] = [:]
            // 1: the scan listed the folder, -1: it is not there any more, 0: nobody knows, as with a disk that is not connected.
            func state(_ f: String) -> Int {
                if result.folders.contains(f) { return 1 }
                if let s = states[f] { return s }
                let up = (f as NSString).deletingLastPathComponent, s = up == f || up.isEmpty ? 0 : state(up), mine = s == 1 ? (result.dirs.contains(f) ? 0 : -1) : s
                states[f] = mine
                return mine
            }
            for i in all.indices {
                let p = all[i]
                guard p.id > 0, !twinRows.contains(i), !touched.contains(p.path) else { continue }
                let there = state(p.folder)
                if there == 0 { continue }
                let missing = there < 0 || !result.seen.contains(p.path)
                if !missing { all[i].seen = serial }
                if missing == p.missing { continue }
                all[i].missing = missing
                if missing { gone.append(p.id) } else { back.append(p.id) }
            }
            // Only marked, not removed: when the file comes back, its star and albums come back with it.
            fresh += back.count
            // When it cannot be written, the next scan finds the same again, so it needs no words.
            try? store?.setMissing(gone, true); try? store?.setMissing(back, false)
            try? store?.setCreated(result.created)
            for (id, t) in result.created { if let i = byId[id] { all[i].created = t } }
            if !gone.isEmpty || !back.isEmpty || scanned > 0 || !result.created.isEmpty {
                soon?.cancel(); soon = nil
                refresh()
                rebuildTrees()
            }
            fresh -= followMoves { f in let s = state(f); return s < 0 || (s == 0 && !FileManager.default.fileExists(atPath: f)) }
            listed = result.folders.count
        }
        for p in touched { changed.insert((p as NSString).deletingLastPathComponent) }
        touched = []
        scan = nil
        scanning = false
        readingNew = false
        if renaming != nil { toScan = []; startRename(); return }
        if whole { lookLater() } else if !s.stop, !quiet, let f = s.roots.first { onNews?(.scanned((f as NSString).lastPathComponent, fresh, !result.skipped.contains(f))) }
        if !toScan.isEmpty { start([toScan.removeFirst()], whole: false) } else if again { again = false; rescan() } else if !changed.isEmpty { lookAtChanges() } else { lookForCopies() }
    }
}

/// Settings written by an older version lack the newer ones: each value is read by itself.
extension Library.Settings {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ to: inout T) { if let v = try? c.decode(T.self, forKey: key) { to = v } }
        read(.mode, &mode); read(.group, &group); read(.theme, &theme); read(.sort, &sort); read(.ascending, &ascending)
        read(.glass, &glass); read(.gap, &gap); read(.tileSize, &tileSize); read(.rowSize, &rowSize)
        read(.wheel, &wheel); read(.viewerFilm, &viewerFilm); read(.subfolders, &subfolders); read(.pictureSize, &pictureSize); read(.autoLook, &autoLook); read(.slides, &slides); read(.panelWidth, &panelWidth); read(.hiddenSections, &hiddenSections); read(.flipped, &flipped)
        read(.start, &start); read(.last, &last); read(.videoApp, &videoApp); read(.drawings, &drawings); read(.highlight, &highlight); read(.map, &map); read(.cache, &cache); read(.quietCopies, &quietCopies); read(.looks, &looks)
    }
}
