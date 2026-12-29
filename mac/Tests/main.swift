import AppKit
import Combine
import SQLite3

// Tests of the core without a window. The same cases as ../tests/core_tests.cpp.
// With an argument: writes the places of tiles into that file, for the comparison with the C++ version.

struct LocalReader: ImageReading {
    func properties(_ path: String) throws -> [String: Any]? {
        guard let f = FileHandle(forReadingAtPath: path) else { throw NotAsked() }
        guard let d = ImageDecoding.info(f) else { return nil }
        return try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any]
    }
    func image(_ path: String, pixels: Int, large: Bool) -> CGImage? { nil }
}

Words.forced = "en"
if CommandLine.arguments.count > 2 { Words.folder = URL(fileURLWithPath: CommandLine.arguments[2]) }
nonisolated(unsafe) var bad = 0, good = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) { if ok { good += 1 } else { bad += 1; print("FAIL line \(line): \(what())") } }
func same<T: Equatable>(_ a: T, _ b: T, line: Int = #line) { check(a == b, "\(a) is not \(b)", line: line) }

@MainActor func picture(_ url: URL, _ w: Int = 60, _ h: Int = 40) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(red: 0, green: 0.4, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let d = CGImageDestinationCreateWithURL(url as CFURL, (url.pathExtension == "png" ? "public.png" : "public.jpeg") as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(d))
}
@MainActor func until(_ seconds: Double = 10, line: Int = #line, _ ok: () -> Bool) {
    let end = Date().addingTimeInterval(seconds)
    while !ok() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    check(ok(), "did not happen in time", line: line)
}
@MainActor func names(_ l: Library) -> [String] { (0..<l.count).map { l.picture($0)!.name } }
@MainActor func find(_ l: Library, _ n: String) -> Int { names(l).firstIndex(of: n) ?? -1 }

let temp = FileManager.default.temporaryDirectory.appendingPathComponent("bamboo-pictures-test-\(UUID().uuidString)")
@MainActor func folder(_ n: String) -> URL { let u = temp.appendingPathComponent(n); try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

func ms(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Int { Grouping.exif(String(format: "%04d:%02d:%02d %02d:05:00", y, m, d, h))! }

// Dates
same(Grouping.week.title(ms(2027, 1, 3)), "Week 53, 28 December 2026 to 3 January 2027")
same(Grouping.week.key(ms(2026, 12, 28)), Grouping.week.key(ms(2027, 1, 3)))
check(Grouping.week.key(ms(2027, 1, 4)) != Grouping.week.key(ms(2027, 1, 3)), "Monday starts a week")
same(Grouping.hour.title(ms(2026, 7, 14, 9)), "14 July 2026, 9:00")
same(Grouping.month.title(ms(2024, 2, 29)), "February 2024")
same(Grouping.day.title(ms(1901, 3, 1)), "1 March 1901")
same(Grouping.dateTimeText(ms(2026, 7, 14, 9)), "14 July 2026, 9:05")
for t in ["2023:02:29 10:00:00", "0000:00:00 00:00:00", "    :  :     :  :  ", ""] { same(Grouping.exif(t), nil) }
var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt; utc.locale = Locale(identifier: "en_GB"); utc.firstWeekday = 2; utc.minimumDaysInFirstWeek = 4
for n in stride(from: -30_000, to: 40_000, by: 37) {    // against the system's calendar
    let c = utc.dateComponents([.year, .month, .day, .weekOfYear, .weekday], from: Date(timeIntervalSince1970: Double(n) * 86_400)), d = Grouping.Day(number: n)
    check(c.year == d.year && c.month == d.month && c.day == d.day && c.weekOfYear == d.week && (c.weekday! + 5) % 7 + 1 == d.weekday, "day \(n): \(d) \(c)")
}

// Tiles
func items(_ grouped: Bool) -> [TileLayout.Item] { (0..<400).map { .init(aspect: $0 % 17 == 0 ? 6 : $0 % 5 == 0 ? 0.66 : 1.5, group: grouped ? $0 / 23 : 0) } }
var golden: [[String: Any]] = []
for mode in TileLayout.Mode.allCases {
    for gap in [0.0, 1, 6, 24] {
        for size in [0.4, 1, 2.4] {
            for grouped in [false, true] {
                let l = TileLayout(items(grouped), .init(mode: mode, width: 1048, gap: gap, size: size, grouped: grouped))
                golden.append(["mode": TileLayout.Mode.allCases.firstIndex(of: mode)!, "gap": gap, "size": size, "grouped": grouped, "length": l.length,
                               "headings": l.headings.map(\.pos), "rects": l.rects.prefix(120).flatMap { [$0.minX, $0.minY, $0.width, $0.height] }])
                if mode == .film { continue }
                let pad = TileLayout.margin(mode, gap), r = l.rects
                for i in r.indices {
                    check(r[i].width > 0 && r[i].height > 0 && r[i].minX >= pad - 0.01 && r[i].maxX <= 1048 - pad + 0.01 && r[i].maxY <= l.length - pad + 0.01, "\(mode) \(gap) \(size): \(r[i])")
                    if i > 0 { check(r[i].minY == r[i - 1].minY ? r[i].minX - r[i - 1].maxX == gap : r[i].minY >= r[i - 1].maxY, "\(mode) gap before \(i)") }
                }
                same(l.headings.count, grouped ? 18 : 0)
                for y in stride(from: 0, to: l.length, by: 333) {
                    let v = l.visible(y, y + 800)
                    for i in r.indices { check(v.contains(i) == (r[i].maxY >= y && r[i].minY <= y + 800), "visible \(i) at \(y)") }
                }
                same(l.index(at: CGPoint(x: r[7].midX, y: r[7].midY)), 7)
            }
        }
    }
}
if CommandLine.arguments.count > 1 {
    try! JSONSerialization.data(withJSONObject: golden).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
do {
    let l = TileLayout(Array(repeating: .init(aspect: 1, group: 0), count: 20), .init(mode: .squares))
    let below = l.neighbour(1, 0, 1)
    same(l.rects[below].minX, l.rects[1].minX)
    same(l.neighbour(below, 0, -1), 1)
    same(l.neighbour(0, 0, -1), 0)
    same(l.neighbour(19, 1, 0), 19)
}

// Folders, albums, and a file that goes away and comes back
do {
    let pics = folder("pics"), data = folder("data"), root = pics.path
    for n in ["a.png", "b.jpg", "Trip/c.jpg", "Trip/Den Kočky/d.jpg", ".hidden/x.jpg"] { picture(pics.appendingPathComponent(n)) }
    try! Data("x".utf8).write(to: pics.appendingPathComponent("notes.txt.jpgx"))
    var inner = 0
    do {
        let l = Library(data: data, reader: LocalReader())
        l.addFolder(pics)
        until { !l.scanning }
        same(l.total, 4)
        same(l.picture(find(l, "a.png"))?.width, 60)
        same(l.folderRows.count, 1)
        l.flip("folder:" + root)
        same(l.folderRows.count, 2)
        same(l.folderRows[1].count, 2)
        l.scope = "folder:" + root + "/Trip"
        same(l.count, 2)
        l.scope = "all"
        l.search = "trip KOCKY"
        same(l.count, 1)
        l.search = ""
        let top = l.createAlbum("Mountains", parent: 0)
        inner = l.createAlbum(" Tatras ", parent: top)
        l.addToAlbum(top, find(l, "a.png"))
        l.addToAlbum(inner, find(l, "a.png"))
        l.addToAlbum(inner, find(l, "c.jpg"))
        same(l.albumRows[0].count, 2)   // each picture once
        same(l.albumRows[1].name, "Tatras")
        l.scope = "album:\(top)"
        same(l.count, 2)
        l.star(find(l, "c.jpg"))
        same(l.starredCount, 1)
        check(FileManager.default.fileExists(atPath: data.appendingPathComponent("albums.json").path), "albums.json")
        l.stop()
    }
    let c = pics.appendingPathComponent("Trip/c.jpg"), away = temp.appendingPathComponent("c.jpg")
    try! FileManager.default.moveItem(at: c, to: away)
    do { let l = Library(data: data, reader: LocalReader()); until { !l.scanning }; same(l.total, 3); same(l.starredCount, 0) }
    try! FileManager.default.moveItem(at: away, to: c)
    do {
        let l = Library(data: data, reader: LocalReader())
        until { !l.scanning }
        same(l.total, 4)
        same(l.starredCount, 1)
        same(l.settings.flipped, ["folder:" + root])
        l.scope = "album:\(inner)"
        same(l.count, 2)
        l.deleteAlbum(l.albumRows[0].album)
        same(l.albumRows.count, 0)
        same(l.scope, "all")
        same(l.total, 4)
        // The whole folder goes away, as a disk that is taken out: nothing is marked as missing.
        let moved = temp.appendingPathComponent("moved")
        try! FileManager.default.moveItem(at: pics, to: moved)
        l.rescan(); until { !l.scanning }
        same(l.total, 4)
        try! FileManager.default.moveItem(at: moved, to: pics)
        l.removeFolder(root)
        same(l.total, 0)
    }
    check(FileManager.default.fileExists(atPath: root + "/a.png"), "the pictures are never touched")
}

// The overview, stars of albums and folders, covers, own order, smart albums and the start
do {
    let pics = folder("albums/pics"), data = folder("albums/data"), root = pics.path
    for (n, w) in [("a.jpg", 60), ("b.jpg", 61), ("c.jpg", 62), ("d.jpg", 63), ("Deep/Inner/e.png", 64)] { picture(pics.appendingPathComponent(n), w) }
    var top = 0, inner = 0, smart = 0
    func cards(_ l: Library) -> [String] { l.cards.map { "\($0.name): \($0.detail)" } }
    do {
        let l = Library(data: data, reader: LocalReader())
        l.addFolder(pics); until { !l.scanning && l.total == 5 }
        l.setSort(.name)
        top = l.createAlbum("Top", parent: 0); inner = l.createAlbum("Inner", parent: top); _ = l.createAlbum("Blank", parent: 0)
        for n in ["a.jpg", "b.jpg", "c.jpg"] { l.addToAlbum(top, find(l, n)) }
        l.addToAlbum(inner, find(l, "d.jpg"))
        l.scope = "albums"
        same(cards(l), ["Blank: No pictures", "Top: 4 pictures, 1 album"]); same(l.count, 0)
        let broken = pics.appendingPathComponent("broken.jpg"); try! Data("no picture".utf8).write(to: broken); l.rescan(); until { !l.scanning && l.total == 6 }
        let bad = l.createAlbum("A bad one", parent: 0); l.scope = "all"; l.addToAlbum(bad, find(l, "broken.jpg")); l.addToAlbum(bad, find(l, "a.jpg")); l.scope = "albums"
        same(l.cards[0].cover?.name, "a.jpg") // the newer one cannot be read
        l.deleteAlbum(bad); try! FileManager.default.removeItem(at: broken); l.rescan(); until { !l.scanning && l.total == 5 }
        check(l.cards[1].cover != nil && l.cards[0].cover == nil, "the app picks a cover")
        l.setMode(.film); check(!l.film && l.length > 0, "the overview looks the same in the film strip"); l.setMode(.tiles)
        l.search = "INN"; same(cards(l), ["Inner: 1 picture"]); l.search = ""
        l.setPaneWidth(700); same(l.cardLayout.columns, 2); same(l.cardLayout.index(at: CGPoint(x: 21, y: 21)), 0); same(l.cardLayout.index(at: CGPoint(x: 5, y: 5)), nil)

        l.scope = "album:\(top)"
        same(cards(l), ["Inner: 1 picture"]); same(names(l), ["a.jpg", "b.jpg", "c.jpg", "d.jpg"])
        check(l.layout.rects[0].minY > l.cardLayout.bottom, "the pictures are below the albums")
        l.setCover(top, find(l, "b.jpg")); l.scope = "albums"; same(l.cards[1].cover?.name, "b.jpg")
        l.scope = "album:\(top)"

        // Groups by folder: from A to Z also when the dates go down, twins with the folder they are in
        do {
            let old = l.scope; l.scope = "all"; l.setGroup(.folder)
            func titles() -> [String] { l.layout.headings.map(l.headingTitle) }
            var folders: [String] = []; for i in 0..<l.count { let f = l.picture(i)!.folder; if folders.last != f { folders.append(f) } }
            let t = titles(); same(folders.count, Set(folders).count); same(t, folders.map { ($0 as NSString).lastPathComponent }); same(l.layout.headings.map(\.count).reduce(0, +), l.count)
            same(t, t.sorted { $0.localizedStandardCompare($1) == .orderedAscending }); check(t.count > 1 && t.contains("Inner"), "folders: \(t)")
            l.setAscending(!l.settings.ascending); same(titles(), t); l.setAscending(!l.settings.ascending)
            let f = FileManager.default, inner = (l.picture(l.layout.headings[t.firstIndex(of: "Inner")!].first)!.folder as NSString), root = (inner.deletingLastPathComponent as NSString).deletingLastPathComponent, n = l.total
            try! f.createDirectory(atPath: root + "/Twin/Inner", withIntermediateDirectories: true); try! f.copyItem(atPath: l.picture(find(l, "a.jpg"))!.path, toPath: root + "/Twin/Inner/twin.jpg")
            l.rescan(); until { l.total == n + 1 && l.layout.headings.count == t.count + 1 }
            check(titles().contains("Deep / Inner") && titles().contains("Twin / Inner") && !titles().contains("Inner"), "twins: \(titles())")
            // Only one folder: what is new or gone elsewhere is not looked at
            var said: [Library.News] = []; let old2 = l.onNews; l.onNews = { said.append($0) }; l.setAutoLook(false)
            let a = l.picture(find(l, "a.jpg"))!.path; func has(_ n: String) -> Bool { names(l).contains(n) }
            try! f.copyItem(atPath: a, toPath: root + "/Twin/Inner/second.jpg"); try! f.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: root + "/Twin/Inner/second.jpg"); try! f.copyItem(atPath: a, toPath: root + "/Deep/other.jpg"); try! f.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_100)], ofItemAtPath: root + "/Deep/other.jpg"); try! f.removeItem(atPath: root + "/Twin/Inner/twin.jpg")
            until { !l.scanning }; l.scanFolder(root + "/Twin"); until { said.count == 1 }; same(said.last, .scanned("Twin", 1, true)); check(has("second.jpg") && !has("twin.jpg") && !has("other.jpg"), "only this folder")
            l.scanFolder(root + "/Twin"); l.scanFolder(root + "/Deep"); l.scanFolder(root + "/Deep"); until { said.count == 3 }
            same(said[1], .scanned("Twin", 0, true)); same(said[2], .scanned("Deep", 1, true)); check(has("other.jpg"), "the second one waits")
            l.scanFolder("/somewhere"); check(!l.scanning, "no folder of the library")
            try! f.removeItem(atPath: root + "/Deep/other.jpg"); try! f.removeItem(atPath: root + "/Twin"); l.scanFolder(root + "/Twin"); until { said.count == 4 }
            same(said[3], .scanned("Twin", 0, false)); check(has("second.jpg"), "a folder that cannot be read stays as it was")
            l.onNews = old2; l.setAutoLook(true); l.rescan(); until { l.total == n }; l.setGroup(.none); l.scope = old
            let nested = l.albumTree.first { $0.name == "Inner" }!.album
            l.hideSection("album:\(nested)", true); l.hideSection("folder:" + root + "/Deep", true)
            check(!l.albumRows.contains { $0.album == nested } && l.albumRows.contains { $0.album == top } && l.albumTree.contains { $0.album == nested } && !l.folderRows.contains { $0.path.hasSuffix("/Deep") }, "single ones are hidden"); same(l.hiddenRows.count, 2)
            l.unfold(nested); check(l.albumRows.contains { $0.album == nested }, "unfolding shows it"); l.hideSection("folder:" + root + "/Deep", false); check(l.hiddenRows.isEmpty, "all is back")
            l.setPanelWidth(1000); same(l.settings.panelWidth, 480); l.setPanelWidth(10); same(l.settings.panelWidth, 180); l.setPanelWidth(232)
        }

        // Own order, also with pictures of the inner album
        l.setGroup(.year)
        l.move([l.picture(3)!.id], to: 0, after: false)
        check(l.inOwnOrder && l.shownGroup == .none && l.layout.headings.isEmpty, "own order has no groups"); same(names(l), ["d.jpg", "a.jpg", "b.jpg", "c.jpg"])
        l.move([l.picture(0)!.id, l.picture(1)!.id], to: 3, after: true); same(names(l), ["b.jpg", "c.jpg", "d.jpg", "a.jpg"])
        l.move([l.picture(0)!.id, l.picture(2)!.id], to: 2, after: false); same(names(l), ["c.jpg", "b.jpg", "d.jpg", "a.jpg"])
        l.search = "a.jpg"; same(l.count, 1); l.search = ""; same(l.count, 4)
        l.setSort(.name); same(names(l), ["a.jpg", "b.jpg", "c.jpg", "d.jpg"]); check(!l.inOwnOrder, "a sorting turns it off")
        l.setOwnOrder(true); same(names(l), ["c.jpg", "b.jpg", "d.jpg", "a.jpg"])
        l.scope = "all"; check(!l.inOwnOrder && l.group == .year, "other places keep their sorting")
        l.addToAlbum(top, find(l, "e.png")); l.scope = "album:\(top)"; same(names(l).last, "e.png")
        l.setGroup(.none)

        // Stars
        l.starPlace("album:\(inner)"); l.starPlace("folder:" + root + "/Deep/Inner"); l.scope = "starred"
        same(cards(l), ["Inner: 1 picture", "Inner: Folder, 1 picture"]); same(l.starredCount, 0); same(l.count, 0)
        check(try! FileManager.default.contentsOfDirectory(atPath: root + "/Deep/Inner") == ["e.png"], "nothing is written into the folder")

        // Smart albums
        l.scope = "all"; check(!l.canSaveRule, "without a search there is nothing to save")
        l.filter.kind = "jpg"; check(l.canSaveRule, "a filter can be saved"); smart = l.createSmartAlbum(" Photos ", l.currentRule)
        l.show("album:\(smart)"); same(l.count, 4); check(l.filter == Filter(), "the search is over")
        l.addToAlbum(smart, ids: [1, 2]); same(l.albumTree.first { $0.album == smart }?.count, 4); check(l.albumTree.first { $0.album == smart }!.smart, "it is known as one")
        picture(pics.appendingPathComponent("new.jpg")); l.rescan(); until { !l.scanning && l.count == 5 }
        same(l.albumTree.first { $0.album == smart }?.count, 5)
        var r = l.album(smart)!.rule!; r.within = "album:\(top)"; l.setRule(smart, r); same(l.count, 4)
        r.within = "album:\(smart)"; l.setRule(smart, r); same(l.album(smart)?.rule?.within, "album:\(top)")
        let second = l.createSmartAlbum("Second", Rule(search: "a.jpg", within: "album:\(smart)")); same(l.albumTree.first { $0.album == second }?.count, 1)
        r.within = "album:\(second)"; l.setRule(smart, r); same(l.album(smart)?.rule?.within, "album:\(top)")
        l.deleteAlbum(second)
        l.setStart("albums"); l.stop()
    }
    do {
        let l = Library(data: data, reader: LocalReader())
        until { !l.scanning }
        l.goToStart(); same(l.scope, "albums"); same(l.cards.map(\.name), ["Blank", "Photos", "Top"]); same(l.cards[2].cover?.name, "b.jpg"); same(l.cards[1].kind, .smart)
        l.scope = "album:\(top)"; same(names(l), ["c.jpg", "b.jpg", "d.jpg", "a.jpg", "e.png"])
        l.scope = "starred"; same(l.cards.count, 2)
        let text = try! JSONSerialization.jsonObject(with: Data(contentsOf: data.appendingPathComponent("albums.json"))) as! [String: Any]
        same(text["starredFolders"] as? [String], [root + "/Deep/Inner"])
        let t = (text["albums"] as! [[String: Any]]).first { $0["name"] as? String == "Top" }!; check((t["cover"] as? String)?.hasSuffix("b.jpg") == true && (t["order"] as? [String])?.count == 4, "the text has the cover and the order: \(t)")
        l.setStart("last"); l.scope = "folder:" + root + "/Deep"; l.stop()
    }
    do { let l = Library(data: data, reader: LocalReader()); l.goToStart(); same(l.scope, "folder:" + root + "/Deep"); until { !l.scanning }; l.setStart("folder:" + root); l.stop() }
    let moved = temp.appendingPathComponent("albums/moved")
    try! FileManager.default.moveItem(at: pics, to: moved)
    do {
        let l = Library(data: data, reader: LocalReader()); var said = ""
        l.onNews = { if case .failed(let t) = $0 { said = t } }
        l.goToStart(); until { l.scope == "all" }; same(said, "pics is not connected"); l.scope = "starred"; until { l.cards.last?.away == true }; same(l.cards.last?.detail, "Folder, not connected"); same(l.settings.start, "folder:" + root); until { !l.scanning }; l.stop()
    }
    try! FileManager.default.moveItem(at: moved, to: pics)
    do {
        let l = Library(data: data, reader: LocalReader()); var said = ""
        l.onNews = { if case .failed(let t) = $0 { said = t } }
        until { !l.scanning }
        l.setStart("album:\(inner)"); l.deleteAlbum(inner); l.goToStart(); same(l.scope, "all"); same(said, "The album chosen for the start is gone")
        l.removeFolder(root); l.scope = "starred"; same(l.cards.count, 0); l.stop()
    }
}

// Selection
do {
    let pics = folder("nine")
    for i in 0..<9 { picture(pics.appendingPathComponent("\(i).png")) }
    let l = Library(data: folder("data2"), reader: LocalReader())
    l.addFolder(pics)
    until { !l.scanning }
    l.toggle(2, range: true)    // Shift with nothing selected sets the start
    l.toggle(5, range: true)
    same(l.selection.count, 4)
    l.toggle(3, range: false)
    same(l.selection.count, 3)
    check(!l.isSelected(3), "3 is not selected")
    l.selectAll()
    same(l.selection.count, 9)
    l.search = "4.png"
    same(l.selection.count, 1)  // what is hidden is not selected
    l.scope = "starred"
    same(l.selection.count, 0)
    l.scope = "all"; l.search = ""
    picture(pics.appendingPathComponent("new.png"))
    until { l.total == 10 }
}

// 50,000 pictures. Their folder is away, as a disk that is not connected, so no files are needed.
do {
    let d = folder("data5")
    var many = (0..<50_000).map { i in
        Picture(path: "/nowhere/pictures/\(i % 300)/IMG_\(i).jpg", camera: "Google Pixel 9 Pro", modified: i, bytes: 1, width: i % 5 == 0 ? 3000 : 4000, height: 3500, taken: ms(2020, 1, 1) + (i * 7_919 % 50_000) * 3_600_000)
    }
    do { let s = try! Store(folder: d); try! s.save(&many); try! s.setRoot("/nowhere/pictures", true) }
    var times: [String] = []
    @MainActor func time(_ what: String, _ limit: Double, _ work: () -> Void) {
        let t = Date(); work(); let took = Date().timeIntervalSince(t) * 1000
        times.append("\(what) \(Int(took.rounded())) ms")
        check(took < limit, "\(what) took \(took) ms")
    }
    var l: Library!
    time("open", 3000) { l = Library(data: d, reader: LocalReader()) }
    same(l.count, 50_000)
    time("search", 400) { l.search = "pixel 2021 499" }
    check(l.count > 0 && l.count < 5000, "found \(l.count)")
    time("all again", 400) { l.search = "" }
    time("size of tiles", 60) { l.setTileSize(1.3) }
    time("group", 100) { l.setGroup(.week) }
    time("sort by name", 1500) { l.setSort(.name) }
    time("search by name", 500) { l.search = "pixel" }
    time("sort by kind", 500) { l.setSort(.kind) }
    time("sort by size", 300) { l.setSort(.size) }
    l.search = ""
    time("select all", 200) { l.selectAll() }
    time("star all", 1500) { l.star() }
    same(l.starredCount, 50_000)
    print("50,000 pictures: " + times.joined(separator: ", "))
}

// Filters. The same cases as in ../tests/core_tests.cpp.
for c in ["2024|2024-01-01|2024-12-31", "2024-02|2024-02-01|2024-02-29", "2024-12|2024-12-01|2024-12-31", "2024-07-15|2024-07-15|2024-07-15", "15. 7. 2024|2024-07-15|2024-07-15", "7/2024|2024-07-01|2024-07-31", " 2024 |2024-01-01|2024-12-31", "2023-02-29||", "24||", "yesterday||", "2024-07-15-3||", "-2024||"] {
    let p = c.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
    same(Filter.date(p[0], end: false).map { Grouping.day($0).iso } ?? "", p[1])
    same(Filter.date(p[0], end: true).map { Grouping.day($0).iso } ?? "", p[2])
}
same(Filter.date("2024-07-15", end: true)! - Filter.date("2024-07-15", end: false)!, 86_399_999)
same(Filter.number("2,5"), 2.5); same(Filter.number("-1"), nil); same(Filter.number("nan"), nil); same(Filter.number("x"), nil)
do {
    let p = Picture(path: "/a/b.JPEG", camera: "Pixel 9", bytes: 2_500_000, width: 4000, height: 3000, taken: ms(2024, 7, 15))
    func passes(_ change: (inout Filter) -> Void) -> Bool { var f = Filter(); change(&f); return f.limits.passes(p) }
    check(passes { $0.from = "2024"; $0.to = "2024" } && !passes { $0.from = "2025" } && !passes { $0.to = "2024-06" }, "by date")
    check(passes { $0.minSize = "2,5"; $0.maxSize = "2.5" } && !passes { $0.minSize = "3" } && !passes { $0.maxSize = "2" }, "by size")
    check(passes { $0.minMp = "12"; $0.maxMp = "12" } && !passes { $0.minMp = "13" } && !passes { $0.maxMp = "11" }, "by resolution")
    check(passes { $0.kind = "jpg"; $0.camera = "Pixel 9"; $0.shape = "landscape" } && !passes { $0.kind = "png" } && !passes { $0.camera = "Pixel" } && !passes { $0.shape = "portrait" }, "by kind, camera and shape")
    check(!passes { $0.starred = true }, "by star")
    var f = Filter(); f.from = "soon"; f.minSize = "1"; f.shape = "square"
    same(f.limits.active, 2); same(f.limits.wrong, ["from"])
}

// Sorting
do {
    let pics = folder("sort"), data = folder("sort-data")
    for (n, day) in [("img 10.png", 3), ("img 9.jpg", 1), ("Img 2.png", 2)] {
        let u = pics.appendingPathComponent(n)
        picture(u)
        try! FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: Double(1_700_000_000 - day * 86_400)), .modificationDate: Date(timeIntervalSince1970: Double(1_700_000_000 + day * 86_400))], ofItemAtPath: u.path)
    }
    let l = Library(data: data, reader: LocalReader())
    l.addFolder(pics)
    until { !l.scanning && l.total == 3 }
    func names() -> [String] { (0..<l.count).map { l.picture($0)!.name } }
    l.setSort(.name); check(l.settings.ascending, "names go up"); same(names(), ["Img 2.png", "img 9.jpg", "img 10.png"])
    l.setAscending(false); same(names(), ["img 10.png", "img 9.jpg", "Img 2.png"])
    l.setSort(.modified); same(names(), ["img 10.png", "Img 2.png", "img 9.jpg"])
    l.setSort(.created); check(!l.settings.ascending, "dates go down"); same(names(), ["img 9.jpg", "Img 2.png", "img 10.png"])
    l.setAscending(true); same(names(), ["img 10.png", "Img 2.png", "img 9.jpg"])
    l.setGroup(.day); same(l.layout.headings.count, 3); same(l.layout.headings.first.map(l.headingTitle), Grouping.day.title(Grouping.wallClock(l.picture(0)!.created)))
    l.setSort(.kind); l.setGroup(.none); same(names(), ["img 9.jpg", "Img 2.png", "img 10.png"])
    l.setGroup(.year); same(names(), ["img 9.jpg", "Img 2.png", "img 10.png"]); l.setGroup(.none)
    picture(pics.appendingPathComponent("img 9a.png")); l.setSort(.name); until { l.total == 4 }
    same(names(), ["Img 2.png", "img 9.jpg", "img 9a.png", "img 10.png"])
    l.setSort(.added); same(names().first, "img 9a.png")
    same(l.present(\.kind), ["jpg", "png"]); l.filter.kind = "jpg"; same(names(), ["img 9.jpg"]); l.filter = Filter(); same(l.count, 4)
    // An index from before the date of creation was kept gets it at the next look, without reading the pictures again.
    l.stop()
    var db: OpaquePointer?
    sqlite3_open(data.appendingPathComponent("library.sqlite").path, &db)
    same(sqlite3_exec(db, "ALTER TABLE pictures DROP COLUMN created", nil, nil, nil), SQLITE_OK); sqlite3_close(db)
    let again = Library(data: data, reader: LocalReader())
    same(again.sorting, .added)
    until { !again.scanning }
    same(again.scanned, 0)
    again.setSort(.created); again.search = "img 10.png"; same(again.picture(0)?.created, (1_700_000_000 - 3 * 86_400) * 1000)
}

// Looking by the clock, and by hand only
do {
    let pics = folder("clock"); picture(pics.appendingPathComponent("a.png"))
    let every = Library.lookEvery; Library.lookEvery = 0.2
    let l = Library(data: folder("data7"), reader: LocalReader())
    l.addFolder(pics)
    until { !l.scanning && l.total == 1 }
    var looks = 0
    let count = l.$scanning.sink { if $0 { looks += 1 } }
    until { looks >= 2 }
    l.setAutoLook(false)
    until { !l.scanning }
    RunLoop.main.run(until: Date().addingTimeInterval(0.3)); looks = 0
    picture(pics.appendingPathComponent("b.png"))
    let end = Date().addingTimeInterval(2.5); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    same(looks, 0)
    l.rescan(); until { l.total == 2 }
    count.cancel(); Library.lookEvery = every
}
// A folder that another computer writes to: BAMBOO_REMOTE=<empty folder>, then put a picture there from elsewhere.
if let remote = ProcessInfo.processInfo.environment["BAMBOO_REMOTE"] {
    let every = Library.lookEvery; Library.lookEvery = 3
    let l = Library(data: folder("data6"), reader: LocalReader())
    l.addFolder(URL(fileURLWithPath: remote))
    until { !l.scanning }
    same(l.total, 0)
    until(40) { l.total == 1 }
    Library.lookEvery = every
}
// A broken file stays in the library
do {
    let pics = folder("broken")
    try! Data("not a picture".utf8).write(to: pics.appendingPathComponent("broken.jpg"))
    let l = Library(data: folder("data3"), reader: LocalReader())
    l.addFolder(pics)
    until { !l.scanning }
    same(l.total, 1)
    same(l.picture(0)?.readable, false)
}
// Languages. That no text is missing is tested in ../../tests/core_tests.cpp, which reads the sources of the Mac too.
if CommandLine.arguments.count > 2 {
    let f = URL(fileURLWithPath: CommandLine.arguments[2])
    for l in Words.languages { same(Words(l.code, in: f).language, l.code) }
    let en = Words("en", in: f), cs = Words("cs", in: f), pl = Words("pl", in: f), fr = Words("fr", in: f)
    same([1, 0, 5].map { en.text("%n pictures", count: $0) }, ["1 picture", "0 pictures", "5 pictures"])
    same([1, 3, 5, 22].map { cs.text("%n pictures", count: $0) }, ["1 obrázek", "3 obrázky", "5 obrázků", "22 obrázků"])
    same([22, 12].map { pl.text("%n pictures", count: $0) }, ["22 obrazy", "12 obrazów"])
    same(fr.text("%n pictures", count: 0), "0 image")
    same(cs.text("MOVE TO TRASH"), "Přesunout do koše"); same(cs.text("Unknown"), "Unknown")
    same(cs.dates.inside?[6], "července"); same(cs.dates.months[6], "Červenec")
    same(Words.fill("%2 a %1, 5 %", ["%2", "x"]), "x a %2, 5 %")
    same(Words("xx", in: f).language, "en")
}
// A file that is not an index
do {
    let d = folder("data4")
    try! Data(repeating: 65, count: 9000).write(to: d.appendingPathComponent("library.sqlite"))
    let l = Library(data: d, reader: LocalReader())
    check(!l.problem.isEmpty, "a damaged index is reported")
    same(l.createAlbum("x", parent: 0), 0)
}

// ---- What must never be lost
@MainActor func sql(_ data: URL, _ what: [String]) {
    var db: OpaquePointer?
    check(sqlite3_open(data.appendingPathComponent("library.sqlite").path, &db) == SQLITE_OK, "the index opens")
    for w in what { check(sqlite3_exec(db, w, nil, nil, nil) == SQLITE_OK, "\(w): \(String(cString: sqlite3_errmsg(db)))") }
    sqlite3_close(db)
}
@MainActor func quiet(_ l: Library) { until { !l.scanning } }
let fm = FileManager.default

// A damaged index does not touch the text of the albums; a new one puts it aside
do {
    let pics = folder("lost/pics"), data = folder("lost/data"), text = data.appendingPathComponent("albums.json")
    picture(pics.appendingPathComponent("a.png"))
    do { let l = Library(data: data, reader: LocalReader()); l.addFolder(pics); quiet(l); l.addToAlbum(l.createAlbum("Dear", parent: 0), 0); l.star(0); l.stop() }
    let kept = try! Data(contentsOf: text), words = String(decoding: kept, as: UTF8.self)
    check(words.contains("Dear") && words.contains("starredPictures") && words.components(separatedBy: "a.png").count == 3, words)
    for end in ["", "-wal", "-shm"] { try? fm.removeItem(at: data.appendingPathComponent("library.sqlite" + end)) }
    try! Data(repeating: 65, count: 20000).write(to: data.appendingPathComponent("library.sqlite"))
    do { let l = Library(data: data, reader: LocalReader()); check(!l.problem.isEmpty, "reported"); same(l.createAlbum("New", parent: 0), 0); same(try! Data(contentsOf: text), kept) }
    try! fm.removeItem(at: data.appendingPathComponent("library.sqlite"))
    let l = Library(data: data, reader: LocalReader())
    check(l.problem.isEmpty && l.createAlbum("New", parent: 0) > 0, "a new one")
    let old = try! fm.contentsOfDirectory(atPath: data.path).filter { $0.hasPrefix("albums-before-") }
    same(old.count, 1); same(try! Data(contentsOf: data.appendingPathComponent(old[0])), kept)
}
// A write that fails is told and not shown as done
do {
    let pics = folder("full/pics"), data = folder("full/data"); picture(pics.appendingPathComponent("a.png"))
    let l = Library(data: data, reader: LocalReader()); l.addFolder(pics); quiet(l)
    let album = l.createAlbum("One", parent: 0), no = "BEGIN SELECT RAISE(ABORT, 'the disk is full'); END"
    var said: [String] = []; l.onError = { said.append($0) }
    sql(data, ["CREATE TRIGGER t1 BEFORE UPDATE OF starred ON pictures " + no, "CREATE TRIGGER t2 BEFORE INSERT ON album_pictures " + no, "CREATE TRIGGER t3 BEFORE INSERT ON pictures " + no])
    l.star(0); same(said.count, 1); check(said.first?.contains("the disk is full") == true, "\(said)"); same(l.starredCount, 0)
    l.addToAlbum(album, 0); same(said.count, 2); same(l.albumRows[0].count, 0)
    picture(pics.appendingPathComponent("b.png"))
    l.rescan(); quiet(l); l.rescan(); quiet(l); same(said.count, 3); same(l.total, 1)     // the second scan says it no more
    sql(data, ["DROP TRIGGER t1", "DROP TRIGGER t2", "DROP TRIGGER t3"])
    l.rescan(); until { !l.scanning && l.total == 2 }
    l.star(find(l, "a.png")); same(l.starredCount, 1); same(said.count, 3)
}
// The own order keeps the place of a picture that is away; numbers of albums are not used twice
do {
    let pics = folder("away/pics"), data = folder("away/data"); for n in "abcd" { picture(pics.appendingPathComponent("\(n).png")) }
    let l = Library(data: data, reader: LocalReader()); l.addFolder(pics); quiet(l); l.setSort(.name); l.setAscending(true)
    let album = l.createAlbum("Own", parent: 0); l.selectAll(); l.addToAlbum(album, nil); l.clearSelection()
    l.scope = "album:\(album)"; l.setOwnOrder(true)
    func order() -> String { names(l).map { String($0.prefix(1)) }.joined() }
    same(order(), "abcd")
    let b = pics.appendingPathComponent("b.png"), aside = pics.appendingPathComponent("b.away")
    try! fm.moveItem(at: b, to: aside); l.rescan(); until { !l.scanning && order() == "acd" }
    l.move([l.picture(2)!.id], to: 0, after: false); same(order(), "dac")
    try! fm.moveItem(at: aside, to: b); l.rescan(); until { !l.scanning && l.count == 4 }; same(order(), "dabc")
    l.deleteAlbum(album); check(l.createAlbum("Next", parent: 0) > album, "a new number")
}
// One picture under two spellings of its name
do {
    let pics = folder("signs/pics"), data = folder("signs/data"), one = "č.png".precomposedStringWithCanonicalMapping, two = one.decomposedStringWithCanonicalMapping
    picture(pics.appendingPathComponent(one))
    do { let l = Library(data: data, reader: LocalReader()); l.addFolder(pics); quiet(l); same(l.total, 1); l.addToAlbum(l.createAlbum("A", parent: 0), 0); l.stop() }
    // The other spelling came from another file system as a second row, with a star.
    let hex = Data((pics.path + "/").utf8 + Array(two.utf8)).map { String(format: "%02x", $0) }.joined(), hex1 = Data((pics.path + "/").utf8 + Array(one.utf8)).map { String(format: "%02x", $0) }.joined()
    sql(data, ["UPDATE pictures SET path=CAST(x'\(hex1)' AS TEXT)", "INSERT INTO pictures(path, modified, bytes, width, height, taken, starred) VALUES(CAST(x'\(hex)' AS TEXT), 1, 1, 5, 5, 1, 1)"])
    for _ in 0..<2 {
        let l = Library(data: data, reader: LocalReader()); quiet(l)
        same(l.total, 1); same(l.starredCount, 1); same(l.albumRows[0].count, 1)
        l.stop()
    }
    // A single row whose spelling the disk gives differently keeps its number, star and albums.
    sql(data, ["DELETE FROM pictures WHERE width=5", "UPDATE pictures SET path=CAST(x'\(hex)' AS TEXT), modified=1, starred=1"])
    let l = Library(data: data, reader: LocalReader()); quiet(l)
    same(l.total, 1); same(l.starredCount, 1); same(l.albumRows[0].count, 1)
}
// A file that cannot be opened now is read again later; a package is no folder; a file taken away by others cannot be brought back
do {
    let pics = folder("shut/pics"), data = folder("shut/data"), a = pics.appendingPathComponent("a.png")
    picture(a); picture(pics.appendingPathComponent("Thing.app/Contents/icon.png"))
    let l = Library(data: data, reader: LocalReader()); l.addFolder(pics); quiet(l)
    same(l.total, 1)
    same(l.picture(0)?.width, 60)
    try! fm.setAttributes([.posixPermissions: 0, .modificationDate: Date(timeIntervalSinceNow: -5000)], ofItemAtPath: a.path)
    let b = pics.appendingPathComponent("b.png"); picture(b); try! fm.setAttributes([.posixPermissions: 0], ofItemAtPath: b.path)
    l.rescan(); until { !l.scanning && l.total == 2 }
    same(l.picture(find(l, "a.png"))?.width, 60)     // what was known stays
    same(l.picture(find(l, "b.png"))?.readable, false)
    for f in [a, b] { try! fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.path) }
    l.rescan(); until { !l.scanning && l.picture(find(l, "b.png"))?.readable == true }
    var news: [Library.News] = []; l.onNews = { news.append($0) }
    l.trash(-2); l.star(-2); same(l.starredCount, 0)
    try! fm.removeItem(at: b); l.trash(find(l, "b.png")); until { l.total == 1 }
    check(news.isEmpty && !l.canUndo, "nothing to undo: \(news)")
    check(fm.fileExists(atPath: a.path), "the other one stays")
    // The disk is gone: the picture is not called deleted.
    let moved = pics.deletingLastPathComponent().appendingPathComponent("moved"); try! fm.moveItem(at: pics, to: moved)
    l.trash(0); until { !news.isEmpty }
    if case .failed = news[0] {} else { check(false, "\(news)") }
    same(l.total, 1); try! fm.moveItem(at: moved, to: pics)
}
// A new name for a folder, given in the app
do {
    let top = folder("rename/pics"), data = folder("rename/data"), root = URL(fileURLWithPath: top.path + "/Fotky ěšč").standardizedFileURL.path      // spelled as the library spells it
    for n in ["Trip/a.png", "Trip/b.png", "Trip/Day/c.png", "Trip2/d.png", "e.png"] { picture(URL(fileURLWithPath: root + "/" + n)) }
    let bytes = try! Data(contentsOf: URL(fileURLWithPath: root + "/Trip/a.png"))
    var album = 0, smart = 0, a = 0
    final class Box: @unchecked Sendable { var moved: [Library.Moved] = [] }
    do {
        let l = Library(data: data, reader: LocalReader()), box = Box()
        var renamed = 0, failed: [String] = []
        l.onNews = { if case .renamed = $0 { renamed += 1 }; if case .failed(let t) = $0 { failed.append(t) } }
        l.onMoved = { box.moved = $0 }
        func done(_ n: Int, line: Int = #line) { until(line: line) { renamed + failed.count == n && !l.scanning } }
        l.addFolder(URL(fileURLWithPath: root)); quiet(l); same(l.total, 5)
        album = l.createAlbum("One", parent: 0); a = l.picture(find(l, "a.png"))!.id
        l.star(find(l, "a.png")); l.addToAlbum(album, find(l, "a.png")); l.addToAlbum(album, find(l, "c.png")); l.setCover(album, find(l, "a.png"))
        l.starPlace("folder:\(root)/Trip"); l.starPlace("folder:\(root)/Trip/Day"); l.hideSection("folder:\(root)/Trip/Day", true); l.setStart("folder:\(root)/Trip")
        smart = l.createSmartAlbum("Smart", Rule(within: "folder:\(root)/Trip/Day"))
        l.scope = "folder:\(root)/Trip"; same(l.count, 3); l.toggle(find(l, "a.png"), range: false)

        // Nothing is ever written over, not even an empty folder.
        l.renameFolder(root + "/Trip", "Trip2"); done(1)
        try! fm.createDirectory(atPath: root + "/Empty", withIntermediateDirectories: false)
        l.renameFolder(root + "/Trip", "Empty"); done(2)
        for bad in [".hidden", "a/b", "..", "@eaDir", "a:b", "Trip.app"] { l.renameFolder(root + "/Trip", bad) }
        same(failed.count, 8); same(renamed, 0); same(l.count, 3)
        check(fm.fileExists(atPath: root + "/Trip/a.png") && fm.fileExists(atPath: root + "/Trip2/d.png") && (try! fm.contentsOfDirectory(atPath: root + "/Empty")).isEmpty, "all stays")

        // While a scan runs, and with a sign of another language
        l.rescan(); l.renameFolder(root + "/Trip", " Výlet "); done(9)
        let now = root + "/Výlet"
        same(renamed, 1); check(!fm.fileExists(atPath: root + "/Trip"), "moved"); same(try! Data(contentsOf: URL(fileURLWithPath: now + "/a.png")), bytes)
        same(l.scope, "folder:" + now); same(l.settings.start, "folder:" + now); same(l.count, 3); same(l.total, 5); same(l.selection, [a]); same(box.moved.count, 3)
        same(l.picture(find(l, "a.png"))?.id, a); same(l.picture(find(l, "a.png"))?.starred, true)
        check(l.isStarred("folder:" + now) && l.isStarred("folder:" + now + "/Day") && l.settings.hiddenSections.contains("folder:" + now + "/Day"), "folders keep what they had")
        let text = try! String(contentsOf: data.appendingPathComponent("albums.json"), encoding: .utf8); check(text.contains("Výlet/a.png") && !text.contains("Trip/"), "the text of the albums")

        // Only capitals differ
        l.renameFolder(now, "VÝLET"); done(10); same(renamed, 2); same(l.count, 3)
        // The folder of the library itself; the ones inside go with it
        l.renameFolder(root, "Fotky 2"); done(11); same(renamed, 3); same(l.roots, [top.path + "/Fotky 2"]); same(l.total, 5)
        l.stop()
    }
    do {
        let l = Library(data: data, reader: LocalReader()); quiet(l)
        same(l.total, 5); same(l.starredCount, 1); l.scope = "album:\(album)"; same(l.count, 2); same(l.album(album)?.cover, a)
        l.scope = "album:\(smart)"; same(l.count, 1); l.stop()
    }
    // The app ended after the disk and before the index.
    let was = top.path + "/Fotky 2", left = top.path + "/Fotky 3"
    sql(data, ["INSERT INTO moves(old, new) VALUES('\(was)', '\(left)')"]); try! fm.moveItem(atPath: was, toPath: left)
    let l = Library(data: data, reader: LocalReader()); quiet(l)
    same(l.roots, [left]); same(l.total, 5); same(l.starredCount, 1)
    // The index cannot be written: the folder gets its old name back.
    var said = 0; l.onError = { _ in said += 1 }
    sql(data, ["CREATE TRIGGER t BEFORE UPDATE OF path ON pictures BEGIN SELECT RAISE(ABORT, 'the disk is full'); END"])
    l.renameFolder(left, "Fotky 4"); until { said == 1 }; quiet(l)
    check(fm.fileExists(atPath: left + "/e.png") && !fm.fileExists(atPath: top.path + "/Fotky 4"), "back"); same(l.total, 5)
    sql(data, ["DROP TRIGGER t"])
}
// Moved and renamed by other programs
do {
    // The temporary folder is reached through a link, and the system tells the real path.
    let root = folder("others/pics").standardizedFileURL.path, data = folder("others/data")
    var n = 0
    func put(_ name: String) {
        let u = URL(fileURLWithPath: root + "/" + name); picture(u, 60 + n, 40)
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + 100 * Double(n))], ofItemAtPath: u.path); n += 1
    }
    for f in ["Trip/a.png", "Trip/b.png", "Trip/Day/c.png", "Other/d.png", "Other/e.png", "Far/f.png"] { put(f) }
    var album = 0, a = 0, d = 0
    func at(_ l: Library, _ name: String) -> Picture? { l.picture(find(l, name)) }
    do {
        let l = Library(data: data, reader: LocalReader()); l.addFolder(URL(fileURLWithPath: root)); quiet(l)
        same(l.roots, [root]); same(l.listed, 5)
        a = at(l, "a.png")!.id; d = at(l, "d.png")!.id
        for f in ["a.png", "c.png", "d.png"] { l.star(find(l, f)) }
        album = l.createAlbum("One", parent: 0); for f in ["a.png", "c.png"] { l.addToAlbum(album, find(l, f)) }
        l.starPlace("folder:\(root)/Trip"); l.hideSection("folder:\(root)/Trip/Day", true)
        let wait = Date().addingTimeInterval(2); while Date() < wait { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }; quiet(l)    // events of the files made above
        try! fm.moveItem(atPath: root + "/Trip", toPath: root + "/Journey")
        until { !l.scanning && at(l, "a.png")?.path == root + "/Journey/a.png" }
        same(l.listed, 3)       // the one above, the new one and Day
        same(l.total, 6); same(l.starredCount, 3); same(at(l, "a.png")?.id, a)
        check(l.isStarred("folder:\(root)/Journey") && l.settings.hiddenSections.contains("folder:\(root)/Journey/Day"), "the folder keeps what it had")
        try! fm.moveItem(atPath: root + "/Other/d.png", toPath: root + "/Far/d.png"); try! fm.moveItem(atPath: root + "/Other/e.png", toPath: root + "/Other/new name.png")
        until { !l.scanning && at(l, "new name.png") != nil && at(l, "d.png")?.path == root + "/Far/d.png" }
        check(l.listed <= 2, "\(l.listed) folders"); same(at(l, "d.png")?.id, d); same(l.total, 6); same(l.starredCount, 3)
        put("Far/g.png"); until { !l.scanning && l.total == 7 }; same(l.listed, 1)
        try! fm.copyItem(atPath: root + "/Far/d.png", toPath: root + "/Far/copy.png"); try! fm.removeItem(atPath: root + "/Other")
        until { !l.scanning && l.total == 7 && at(l, "copy.png") != nil }; same(at(l, "copy.png")?.starred, false)
        l.stop()
    }
    try! fm.moveItem(atPath: root + "/Journey", toPath: root + "/Trip 2")
    try! fm.createDirectory(atPath: root + "/Deep", withIntermediateDirectories: false); try! fm.moveItem(atPath: root + "/Far/d.png", toPath: root + "/Deep/d.png")
    let l = Library(data: data, reader: LocalReader()); quiet(l); until { l.starredCount == 3 }
    same(at(l, "a.png")?.path, root + "/Trip 2/a.png"); same(at(l, "d.png")?.id, d); check(l.isStarred("folder:\(root)/Trip 2"), "also when the app does not run")
    l.scope = "album:\(album)"; same(l.count, 2)
}
// One picture of a series is deleted: the other ones have the same size and time, and get nothing of it
do {
    let pics = folder("series/pics"), l = Library(data: folder("series/data"), reader: LocalReader())
    func put(_ n: String) { let u = pics.appendingPathComponent(n); picture(u); try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: u.path) }
    put("1.png"); put("In/2.png"); l.addFolder(pics); quiet(l); l.star(find(l, "1.png"))
    for n in ["In/2.png", "In/3.png"] { put(n); l.rescan(); quiet(l) }
    same(l.total, 3); try! fm.removeItem(at: pics.appendingPathComponent("1.png")); l.rescan(); until { !l.scanning && l.total == 2 }
    same(l.starredCount, 0)
}
// Every setting comes back from the disk
do {
    var s = Library.Settings()
    s.mode = "film"; s.group = "day"; s.theme = "dark"; s.sort = "name"; s.ascending = true; s.gap = 1; s.tileSize = 2; s.rowSize = 3; s.glass = 0.1; s.wheel = "zoom"; s.viewerFilm = true
    s.pictureSize = "fill"; s.autoLook = false; s.slides = false; s.panelWidth = 300; s.hiddenSections = ["x"]; s.subfolders = false; s.flipped = ["y"]; s.start = "last"; s.last = "starred"
    let plain = Mirror(reflecting: Library.Settings()).children.map { "\($0.value)" }
    for (n, c) in Mirror(reflecting: s).children.enumerated() { check("\(c.value)" != plain[n], "\(c.label!) is not tested here") }
    same(try! JSONDecoder().decode(Library.Settings.self, from: JSONEncoder().encode(s)), s)
}

try? FileManager.default.removeItem(at: temp)
print(bad == 0 ? "ALL PASSED (\(good) checks)" : "FAILED \(bad) of \(good + bad)")
exit(bad == 0 ? 0 : 1)
