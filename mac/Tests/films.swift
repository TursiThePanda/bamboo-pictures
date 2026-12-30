import AVFoundation
import Foundation

/// Videos in the library: what is read of them, where they stand and what is never done with them.
@MainActor func filmTests() {
    let root = folder("films"), fm = FileManager.default, reader = LocalReader()
    func at(_ n: String) -> URL { root.appendingPathComponent(n) }
    func date(_ u: URL, _ d: Date) { try! fm.setAttributes([.modificationDate: d], ofItemAtPath: u.path) }
    func read(_ n: String) -> Picture { let v = try! at(n).resourceValues(forKeys: Scan.keys); return Metadata.read(Scan.fresh(at(n).path, v), with: reader) }

    // Words
    same([0, 7, 59.9, 60, 3599, 3600, 36_061].map(Picture.time), ["0:00", "0:07", "0:59", "1:00", "59:59", "1:00:00", "10:01:01"]); same(Picture.time(.nan), "0:00"); same(Picture.time(-5), "0:00")
    check(Picture(path: "/a/B.MOV").video && Picture(path: "/a/b.m2ts").video && !Picture(path: "/a/b.jpg").video && !Picture(path: "/a/b.ts").video, "by the name")
    check(Metadata.pictures.isDisjoint(with: Metadata.videos), "a kind is one of both")

    // Size, length and date
    film(at("plain.mp4")); film(at("turned.mov"), frames: 50, turned: true)
    film(at("phone.mov"), notes: [.quickTimeMetadataCreationDate: "2026-07-04T15:20:30+0900", .quickTimeMetadataMake: "Apple", .quickTimeMetadataModel: "iPhone 20"])
    let made = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 2).rounded(.down)); date(at("plain.mp4"), made)
    let plain = read("plain.mp4"), turned = read("turned.mov"), phone = read("phone.mov")
    same([plain.width, plain.height], [320, 240]); check(abs(plain.length - 1600) < 60, "length \(plain.length)"); check(plain.readable && !plain.editable && !plain.takenFromFile, "a video")
    same([turned.width, turned.height], [240, 320]); check(abs(turned.length - 2000) < 60, "length \(turned.length)")
    same(phone.taken, Grouping.exif("2026:07:04 15:20:30")!); same(phone.camera, "Apple iPhone 20")
    check(abs(plain.taken - Grouping.wallClock(Int(made.timeIntervalSince1970 * 1000))) < 60_000, "now, in the time of this place")

    // The date in the head: UTC, the time of the place, or never set
    struct Said: ImageReading {
        var told: [String: Int]
        func film(_ path: String) throws -> [String: Any]? { told }
        func properties(_ path: String) throws -> [String: Any]? { nil }
        func image(_ path: String, pixels: Int, large: Bool) -> CGImage? { nil }
        func original(_ path: String, pixels: Int, deep: Bool) -> CGImage? { nil }
        func turn(_ path: String, orientation: Int, to: String) -> Bool { false }
        func write(_ pixels: IOSurface, _ e: Encoding, details path: String, to: String) -> Bool { false }
        func check(_ path: String, kind: String) -> Health { .unknown }
    }
    func taken(_ made: Int, file: Int, length: Int = 30_000) -> Picture { Metadata.read(Picture(path: "/a.mp4", modified: file), with: Said(told: ["width": 10, "height": 10, "length": length, "made": made])) }
    let noon = 1_783_166_400_000, shift = Grouping.wallClock(noon) - noon       // 4 July 2026, 12:00 UTC
    same(taken(noon, file: noon + 30_000).taken, noon + shift)                                  // a phone: UTC, the file written at the end
    same(taken(noon + shift, file: noon + 30_000).taken, noon + shift)                          // a camera: the time of the place
    same(taken(noon, file: noon + 9 * 86_400_000).taken, noon + shift)                          // copied later: nothing tells, so UTC
    check(taken(0, file: noon).takenFromFile && taken(-2_082_844_800_000, file: noon).takenFromFile, "a clock that was not set"); same(taken(0, file: noon).taken, noon + shift)

    // They come little by little, and it is told before the first one is read
    let many = folder("films-many"); for i in 0..<40 { try! Data([1]).write(to: many.appendingPathComponent("\(i).mov")) }
    final class Told: @unchecked Sendable { var begun = 0, parts: [Int] = [], early = false }
    let told = Told(), scan = Scan(roots: [many.path], known: [:], again: false, reader: Said(told: ["width": 10, "height": 10, "length": 1000]))
    let all = scan.run(begun: { told.begun += 1; told.early = told.parts.isEmpty }) { told.parts.append($0.count) }
    check(told.begun == 1 && told.early && told.parts.reduce(0, +) == 40 && told.parts.allSatisfy { $0 <= Scan.films } && all.seen.count == 40, "in small parts: \(told.parts)")
    let known = Dictionary(uniqueKeysWithValues: all.seen.map { p in let q = Scan.fresh(p, try! URL(fileURLWithPath: p).resourceValues(forKeys: Scan.keys)); return (p, Scan.Known(id: 1, modified: q.modified, bytes: q.bytes, created: q.created, read: true)) })
    _ = Scan(roots: [many.path], known: known, again: false, reader: Said(told: [:])).run(begun: { told.begun += 1 }) { told.parts.append($0.count) }; same(told.begun, 1)

    // Pictures too: few at first, then more on a fast disk
    let shots = folder("shots-many"); for i in 0..<500 { try! Data([1]).write(to: shots.appendingPathComponent("\(i).jpg")) }
    let quick = Told(); _ = Scan(roots: [shots.path], known: [:], again: false, reader: Said(told: [:])).run(begun: { quick.begun += 1 }) { quick.parts.append($0.count) }
    check(quick.begun == 1 && quick.parts.first ?? 99 <= 24 && quick.parts.max() ?? 0 > 40 && quick.parts.reduce(0, +) == 500, "pictures: \(quick.parts)")
    same([Scan.next(24, took: 0.1), Scan.next(150, took: 0.1), Scan.next(48, took: 1), Scan.next(48, took: 3), Scan.next(12, took: 9)], [48, 200, 48, 24, 12])

    // One frame
    let f = FilmDecoding.frame(FileHandle(forReadingAtPath: at("turned.mov").path)!, kind: "mov", maxPixels: 160); same(f.map { [$0.width, $0.height] }, [120, 160])

    // Broken ones are shown as such and nothing hangs
    let whole = try! Data(contentsOf: at("plain.mp4"))
    try! whole.prefix(whole.count / 3).write(to: at("cut.mp4")); try! Data(repeating: 0, count: 50_000).write(to: at("zeros.mov")); try! Data("text".utf8).write(to: at("text.avi")); fm.createFile(atPath: at("empty.mp4").path, contents: nil)
    for n in ["cut.mp4", "zeros.mov", "text.avi", "empty.mp4"] {
        let p = read(n); check(!p.readable && p.takenFromFile && p.length == 0, "\(n) cannot be read"); check(FilmDecoding.frame(FileHandle(forReadingAtPath: at(n).path)!, kind: at(n).pathExtension, maxPixels: 100) == nil, "no frame of \(n)")
    }
    for n in ["cut.mp4", "zeros.mov", "text.avi", "empty.mp4"] { try! fm.removeItem(at: at(n)) }

    // Sound alone is no video with a picture
    picture(at("still.jpg"), 60, 40)
    let before = state(root), data = folder("films-data"), l = Library(data: data, reader: reader); l.addFolder(root); until { !l.scanning && l.total == 4 }
    l.setSort(.name); l.setAscending(true); same(names(l), ["phone.mov", "plain.mp4", "still.jpg", "turned.mov"])
    l.filter.kind = "video"; l.refresh(); until { l.count == 3 }; l.filter.kind = "mp4"; until { l.count == 1 }; l.filter = Filter(); until { l.count == 4 }
    // Nothing is ever written to a video
    var said: [String] = []; l.onNews = { if case .failed(let t) = $0 { said.append(t) } }
    let i = find(l, "plain.mp4"); l.turn(i, clockwise: true); l.setLook(Edits.Look(), i); same(said, ["Videos cannot be edited", "Videos cannot be edited"])
    var why: String?; l.setEdits(l.picture(i)!, Edits()) { why = $0 }; same(why, "Videos cannot be edited")
    for k in [Making.Kind.resize, .convert, .export] { l.make(Making(kind: k, encoding: .init(), replace: k == .convert, folder: k == .export ? data.path : ""), i) }; same(l.work, nil); RunLoop.main.run(until: Date().addingTimeInterval(0.2)); same(state(root), before)
    // Turning all turns only the picture
    l.selectAll(); l.turn(clockwise: true); until { l.work == nil && l.picture(find(l, "still.jpg"))?.width == 40 }
    let after = state(root); check(before.keys.filter { $0.hasSuffix(".mov") || $0.hasSuffix(".mp4") }.allSatisfy { after[$0] == before[$0] }, "the videos are as they were"); l.clearSelection()
    // Stars and albums
    l.star(i); same(l.starredCount, 1); let a = l.createAlbum("Films", parent: 0); l.addToAlbum(a, i); same(l.albumTree.first { $0.album == a }?.count, 1)
    l.setVideoApp("org.example.player")
    // The length is kept
    l.stop()
    let again = Library(data: data, reader: reader); until { !again.scanning && again.count == 4 }; again.setSort(.name); again.setAscending(true); same(again.picture(find(again, "turned.mov"))?.length, turned.length); same(again.settings.videoApp, "org.example.player")
}
