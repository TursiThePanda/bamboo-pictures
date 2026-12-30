import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// A picture whose colour tells the place: red grows to the right, green down.
private func ramp(_ w: Int, _ h: Int) -> CGImage {
    var b = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w { b[(y * w + x) * 4] = UInt8(x * 255 / (w - 1)); b[(y * w + x) * 4 + 1] = UInt8(y * 255 / (h - 1)); b[(y * w + x) * 4 + 2] = 40 } }
    let c = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Drawing.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    return c.makeImage()!
}
/// Colours in sRGB, 0 to 1.
private func colour(_ i: CGImage, _ x: Double, _ y: Double) -> (Double, Double, Double) {
    var b = [UInt8](repeating: 0, count: 4)
    let c = CGContext(data: &b, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: Drawing.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .none
    let px = min(Double(i.width) - 1, max(0, (x * Double(i.width)).rounded(.down))), py = min(Double(i.height) - 1, max(0, (y * Double(i.height)).rounded(.down)))
    c.draw(i, in: CGRect(x: -px, y: py + 1 - Double(i.height), width: Double(i.width), height: Double(i.height)))
    return (Double(b[0]) / 255, Double(b[1]) / 255, Double(b[2]) / 255)
}
private func save(_ i: CGImage, _ u: URL, _ type: String, _ more: [CFString: Any] = [:]) {
    let d = CGImageDestinationCreateWithURL(u as CFURL, type as CFString, 1, nil)!
    CGImageDestinationAddImage(d, i, more as CFDictionary)
    precondition(CGImageDestinationFinalize(d))
}
private func facts(_ path: String) -> [CFString: Any] {
    let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    return CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as! [CFString: Any]
}
private func time(_ path: String) -> Double { (try! FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as! Date).timeIntervalSince1970 }

@MainActor func editTests() {
    let fm = FileManager.default, w = 320, h = 200, size = CGSize(width: w, height: h), source = ramp(w, h)
    // Turns and mirrors
    var e = Edits()
    e.crop = Part(x: 0.1, y: 0.2, w: 0.5, h: 0.3)
    var t = e
    for _ in 0..<4 { t.turn(clockwise: true) }
    func near(_ a: Edits, _ b: Edits) -> Bool { a.turns == b.turns && a.mirrored == b.mirrored && a.angle == b.angle && abs(a.crop.x - b.crop.x) + abs(a.crop.y - b.crop.y) + abs(a.crop.w - b.crop.w) + abs(a.crop.h - b.crop.h) < 1e-9 }
    check(near(t, e), "four turns are none"); t.turn(clockwise: true); t.turn(clockwise: false); check(near(t, e), "there and back"); t.mirror(); t.mirror(); check(near(t, e), "two mirrors are none")
    // What is drawn is what the geometry says, for all ways to turn it
    for turns in 0..<4 { for mirrored in [false, true] { for angle in [0.0, 7, -20] {
        var e = Edits()
        e.turns = turns; e.mirrored = mirrored; e.angle = angle
        e.crop = Edits.fitted(Part(x: 0.1, y: 0.15, w: 0.6, h: 0.5), angle, e.turned(size))
        check(Edits.filled(e.crop, angle, e.turned(size)) && e.crop.sane, "the crop is filled")
        let i = Drawing.image(source, e)!, r = e.result(size)
        check(i.width == Int(r.width) && i.height == Int(r.height), "the size is as told: \(i.width) \(r)")
        for (x, y) in [(0.1, 0.1), (0.9, 0.2), (0.5, 0.5), (0.2, 0.9)] {
            let c = colour(i, x, y), o = e.origin(CGPoint(x: x, y: y), size), s = e.seen(o, size)
            check(abs(s.x - x) + abs(s.y - y) < 1e-9, "there and back: \(s)")
            check(abs(c.0 - o.x) < 0.02 && abs(c.1 - o.y) < 0.02, "turns \(turns) mirrored \(mirrored) angle \(angle) at \(x) \(y): \(c) is not \(o)")
        }
        // The same edit after a turn shows the same picture turned
        var n = e; n.turn(clockwise: true)
        let j = Drawing.image(source, n)!, a = colour(i, 0.2, 0.3), b = colour(j, 0.7, 0.2)
        check(abs(a.0 - b.0) < 0.02 && abs(a.1 - b.1) < 0.02, "turned: \(a) \(b)")
        n = e; n.mirror()
        let k = Drawing.image(source, n)!, d = colour(k, 0.8, 0.3)
        check(abs(a.0 - d.0) < 0.02 && abs(a.1 - d.1) < 0.02, "mirrored: \(a) \(d)")
    } } }
    for angle in stride(from: -45.0, through: 45, by: 5) { for c in [Part.whole, Part(x: 0, y: 0, w: 0.2, h: 0.2), Part(x: 0.7, y: 0.6, w: 0.3, h: 0.4)] {
        let f = Edits.fitted(c, angle, size); check(Edits.filled(f, angle, size) && f.sane && f.w > 0.3 * c.w && abs(f.w / f.h - c.w / c.h) < 1e-6, "fitted \(angle) \(c) \(f)")
    } }
    // Covers hide what is under them, also after a turn
    for pixels in [false, true] {
        var e = Edits(); e.turns = 1
        e.covers = [.init(part: e.origin(Part(x: 0.2, y: 0.2, w: 0.3, h: 0.2), size)!, pixels: pixels)]
        let i = Drawing.image(source, e)!, plain = { var p = e; p.covers = []; return Drawing.image(source, p)! }()
        if pixels { check(colour(i, 0.21, 0.21) == colour(i, 0.22, 0.215), "one square") } else { check(colour(i, 0.35, 0.3) == (0, 0, 0), "black: \(colour(i, 0.35, 0.3))") }
        for (x, y) in [(0.15, 0.3), (0.55, 0.3), (0.35, 0.15), (0.35, 0.45)] { let a = colour(i, x, y), b = colour(plain, x, y); check(abs(a.0 - b.0) + abs(a.1 - b.1) < 0.02, "only the part is covered") }
    }
    // Light
    var l = Edits.Look()
    for n in 0...100 { check(abs(l.curve(Double(n) / 100) - Double(n) / 100) < 1e-9, "nothing changes nothing") }
    for hi in [-100.0, 0, 100] { for sh in [-100.0, 0, 100] { for co in [-100.0, 0, 100] {
        l.highlights = hi; l.shadows = sh; l.contrast = co
        let v = (0...200).map { l.curve(Double($0) / 100) }
        check(zip(v, v.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 } && v[0] < 0.001 && v.allSatisfy { $0 >= 0 && $0 <= 1 }, "the curve never goes back: \(hi) \(sh) \(co)")
    } } }
    let grey = { () -> CGImage in let c = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: Drawing.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 40, height: 40)); return c.makeImage()! }()
    func looked(_ change: (inout Edits.Look) -> Void) -> (Double, Double, Double) { var e = Edits(); change(&e.look); return colour(Drawing.image(grey, e)!, 0.5, 0.5) }
    let same = looked { $0.sharpness = 50 }; check(abs(same.0 - 0.5) < 0.01, "sharpness leaves an even place alone \(same)")
    check(abs(looked { $0.exposure = 1 }.0 - 0.686) < 0.02, "one stop is twice the light: \(looked { $0.exposure = 1 })")
    let warm = looked { $0.warmth = 60 }, pink = looked { $0.tint = 60 }; check(warm.0 > 0.52 && warm.2 < 0.48, "warm \(warm)"); check(pink.1 < pink.0 && pink.1 < pink.2, "tint \(pink)")
    check(looked { $0.shadows = 60 }.0 > 0.51 && looked { $0.highlights = -60 }.0 <= 0.51 && looked { $0.contrast = 50 }.0 < 0.52, "tones")
    do { var e = Edits(); e.look.saturation = -100; let c = colour(Drawing.image(source, e)!, 0.9, 0.1); check(abs(c.0 - c.1) < 0.02 && abs(c.1 - c.2) < 0.02, "no colour left: \(c)") }
    do { var dark = [Int](repeating: 0, count: 256); for n in 5..<70 { dark[n] = 10 }; let p = Edits.Look.proposed(dark); check(p.exposure > 0.3 && p.exposure <= 1.5, "a dark picture gets light: \(p)")
        var even = [Int](repeating: 10, count: 256); even[0] = 11; let q = Edits.Look.proposed(even); check(abs(q.exposure) < 0.35, "an even one is left nearly alone: \(q)"); check(Edits.Look.proposed([]) == Edits.Look(), "nothing to go by") }

    moreTests(source, grey)

    // Beside the picture
    let f = temp.appendingPathComponent("edits"); try! fm.createDirectory(at: f, withIntermediateDirectories: true)
    let a = f.appendingPathComponent("a.jpg").path
    e.look.exposure = 0.5; e.angle = 3; e.covers = [.init(part: Part(x: 0, y: 0, w: 0.1, h: 0.1), pixels: true)]
    try! e.write(a); same2(try! Edits.read(a), e); check(Edits.stamp(a) > 0, "it has a time")
    try! Edits().write(a); check(try! Edits.read(a) == nil && Edits.stamp(a) == 0, "no edits, no file")
    for text in ["{\"version\": 3}", "nonsense", "{\"version\":1,\"crop\":{\"x\":0,\"y\":0,\"w\":-1,\"h\":1}}", "{\"version\":1,\"angle\":1e99}"] {
        try! text.write(toFile: a + ".bamboo", atomically: true, encoding: .utf8)
        check((try? Edits.read(a)) == nil && (try? e.write(a)) == nil && (try! String(contentsOfFile: a + ".bamboo", encoding: .utf8)) == text, "what is not understood stays: \(text)")
    }
    try! "{\"version\":1,\"look\":{\"exposure\":99}}".write(toFile: a + ".bamboo", atomically: true, encoding: .utf8); same2(try! Edits.read(a)?.look.exposure, 3)
    try! fm.removeItem(atPath: a + ".bamboo")

    // Saving
    let reader = LocalReader(), exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: "2020:05:06 07:08:09"], gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 50.0, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 14.0, kCGImagePropertyGPSLongitudeRef: "E"]
    let details: [CFString: Any] = [kCGImagePropertyExifDictionary: exif, kCGImagePropertyGPSDictionary: gps, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test"], kCGImagePropertyOrientation: 6]
    save(source, URL(fileURLWithPath: a), "public.jpeg", details)
    try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: a)
    setxattr(a, "cz.test", "x", 1, 0, 0)
    func row(_ path: String) -> Picture { var p = Scan.fresh(path, try! URL(fileURLWithPath: path).resourceValues(forKeys: Scan.keys)); p.edited = Edits.stamp(path); return Metadata.read(p, with: reader) }
    same2(row(a).width, h)
    for format in Encoding.Format.allCases {
        for place in [true, false] {
            let made = try! Making(kind: .convert, encoding: Encoding(format: format, quality: 0.95, place: place)).make(row(a), with: reader), p = facts(made.path), x = p[kCGImagePropertyExifDictionary] as? [CFString: Any]
            check(p[kCGImagePropertyPixelWidth] as? Int == h && p[kCGImagePropertyPixelHeight] as? Int == w && (p[kCGImagePropertyOrientation] as? Int ?? 1) == 1, "\(format) is upright")
            check(x?[kCGImagePropertyExifDateTimeOriginal] as? String == "2020:05:06 07:08:09" && row(made.path).camera == "Test", "\(format) keeps date and camera: \(p)")
            check((p[kCGImagePropertyGPSDictionary] != nil) == place, "\(format) has a place only when asked: \(place)")
            check(abs(time(made.path) - 1_600_000_000) < 1, "\(format) has the time of the original")
            let i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: made.path) as CFURL, nil)!, 0, nil)!, c = colour(i, 0.75, 0.25)      // a turn clockwise: x is 1 - y of the original
            check(abs(c.0 - 0.25) < 0.04 && abs(c.1 - 0.25) < 0.04, "\(format) looks the same: \(c)")
            try! fm.removeItem(atPath: made.path)
        }
        let made = try! Making(kind: .convert, encoding: Encoding(format: format, details: false, place: false)).make(row(a), with: reader), p = facts(made.path)
        check((p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] == nil && p[kCGImagePropertyGPSDictionary] == nil && row(made.path).camera.isEmpty, "\(format) without details: \(p)")
        try! fm.removeItem(atPath: made.path)
    }
    do {    // sizes and names
        let m = try! Making(kind: .resize, size: .percent(50)).make(row(a), with: reader); same2(m.path, f.appendingPathComponent("a (1).jpg").path); same2(row(m.path).width, 100); same2(row(m.path).height, 160)
        let n = try! Making(kind: .export, size: .longest(64)).make(row(a), with: reader); same2(n.path, f.appendingPathComponent("a (2).jpg").path); same2(row(n.path).height, 64); same2(row(n.path).width, 40)
        let o = try! Making(kind: .export, size: .longest(5000)).make(row(a), with: reader); same2(row(o.path).height, 320)      // never larger
        let big = try! Making(kind: .resize, size: .percent(200)).make(row(a), with: reader); same2(row(big.path).height, 640)
        check(throws2 { _ = try Making(kind: .resize, size: .percent(9000)).make(row(a), with: reader) }, "too large"); for x in [m, n, o, big] { try! fm.removeItem(atPath: x.path) }
    }
    do {    // what would lose something is not replaced
        let u = f.appendingPathComponent("two.gif"), d = CGImageDestinationCreateWithURL(u as CFURL, "com.compuserve.gif" as CFString, 2, nil)!
        for _ in 0..<2 { CGImageDestinationAddImage(d, source, nil) }; check(CGImageDestinationFinalize(d), "two pictures in a file")
        var why: Making.Problem?; do { _ = try Making(kind: .convert, replace: true).make(row(u.path), with: reader) } catch { why = error as? Making.Problem }
        if case .frames? = why {} else { check(false, "refused: \(String(describing: why))") }; check(fm.fileExists(atPath: u.path), "and still there")
        let c = try! Making(kind: .convert).make(row(u.path), with: reader); check(row(c.path).width == w, "a copy of the first one is fine"); try! fm.removeItem(atPath: c.path); try! fm.removeItem(at: u)
    }
    do {    // a turn by the mark: the picture data stay, and so does what other programs put behind them
        let tail = Data("MOTION".utf8), before = try! Data(contentsOf: URL(fileURLWithPath: a)); try! (before + tail).write(to: URL(fileURLWithPath: a)); setxattr(a, "cz.test", "x", 1, 0, 0)
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: a)
        try! Making.turn(row(a), clockwise: true, with: reader)
        let after = try! Data(contentsOf: URL(fileURLWithPath: a)), sos = Data([0xFF, 0xDA])
        same2(facts(a)[kCGImagePropertyOrientation] as? Int, 3); check(after.suffix(tail.count) == tail, "the end of the file stays")
        check(after[after.range(of: sos)!.lowerBound...] == (before + tail)[before.range(of: sos)!.lowerBound...], "the data of the picture are the same")
        check(abs(time(a) - 1_600_000_001) < 0.01, "a second later: \(time(a))"); check(getxattr(a, "cz.test", nil, 0, 0, 0) == 1, "tags stay"); check(Edits.stamp(a) == 0, "no edits")
        try! Making.turn(row(a), clockwise: false, with: reader); same2(facts(a)[kCGImagePropertyOrientation] as? Int, 6)
        for o in 1...8 { same2(Making.turned(Making.turned(o, clockwise: true), clockwise: false), o) }
        for (type, name) in [("public.heic", "b.heic"), ("public.png", "b.png"), ("public.tiff", "b.tiff")] {
            let u = f.appendingPathComponent(name); save(source, u, type); try! Making.turn(row(u.path), clockwise: true, with: reader)
            same2(facts(u.path)[kCGImagePropertyOrientation] as? Int, 6); check(Edits.stamp(u.path) == 0, "\(name) has the mark"); same2(row(u.path).width, h)
        }
        let v = f.appendingPathComponent("b.avif"); save(source, v, "public.avif"); let old = try! Data(contentsOf: v)
        try! Making.turn(row(v.path), clockwise: true, with: reader); check(Edits.stamp(v.path) > 0 && (try! Data(contentsOf: v)) == old, "an edit where there is no mark"); same2(row(v.path).width, h)
        for _ in 0..<3 { try! Making.turn(row(v.path), clockwise: true, with: reader) }; same2(Edits.stamp(v.path), 0)     // all the way round is nothing
    }
    try! fm.removeItem(at: f)

    // In a library
    let root = temp.appendingPathComponent("edit-library"); try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    for n in ["one", "two", "three"] { save(source, root.appendingPathComponent(n + ".jpg"), "public.jpeg", details) }
    let lib = Library(data: temp.appendingPathComponent("edit-data"), reader: reader)
    var news: [Library.News] = []; lib.onNews = { news.append($0) }
    lib.addFolder(root); until { !lib.scanning && lib.count == 3 }
    let one = lib.picture(find(lib, "one.jpg"))!
    lib.star(find(lib, "one.jpg")); let album = lib.createAlbum("A", parent: 0); lib.addToAlbum(album, find(lib, "one.jpg"))
    func now(_ n: String) -> Picture? { let i = find(lib, n); return i < 0 ? nil : lib.picture(i) }
    lib.turn(find(lib, "one.jpg"), clockwise: true); until { now("one.jpg")?.width == w }; check(now("one.jpg")!.id == one.id && now("one.jpg")!.starred, "it is the same picture")
    var cut = Edits(); cut.crop = Part(x: 0, y: 0, w: 0.5, h: 0.5); var said: String? = "x"
    lib.setEdits(now("one.jpg")!, cut) { said = $0 }; until { said == nil }; same2(now("one.jpg")!.width, w / 2); check(now("one.jpg")!.edited > 0, "the index knows of the edits")
    lib.turn(find(lib, "one.jpg"), clockwise: true); until { now("one.jpg")?.width == h / 2 }; same2(facts(root.path + "/one.jpg")[kCGImagePropertyOrientation] as? Int, 3)      // the turn went into the edits
    do { let again = Library(data: lib.data, reader: reader); same2(again.count, 3); same2(again.picture(find(again, "one.jpg"))?.width, h / 2); same2(again.picture(find(again, "one.jpg"))?.edited, now("one.jpg")!.edited); again.stop() }
    // Edits that another computer wrote, or took away
    try! fm.removeItem(atPath: root.path + "/one.jpg.bamboo"); lib.rescan(); until { !lib.scanning && now("one.jpg")?.width == w }; same2(now("one.jpg")!.edited, 0)
    try! cut.write(root.path + "/one.jpg"); lib.rescan(); until { now("one.jpg")?.width == w / 2 }
    // The look for many
    lib.selectAll(); var look = Edits.Look(); look.warmth = 20; lib.setLook(look); until { now("two.jpg")!.edited > 0 && now("three.jpg")!.edited > 0 && lib.work == nil }
    same2(try! Edits.read(root.path + "/one.jpg")!.crop, cut.crop); same2(try! Edits.read(root.path + "/one.jpg")!.look, look)
    lib.clearSelection(); lib.revert(find(lib, "two.jpg")); until { now("two.jpg")!.edited == 0 }
    // Copies with the edits in them, then replacing and back
    lib.make(Making(kind: .resize, size: .percent(50)), find(lib, "one.jpg")); until { lib.count == 4 }; same2(now("one (1).jpg")?.width, w / 4); same2(now("one (1).jpg")?.edited, 0); check(!now("one (1).jpg")!.starred, "a copy is a new picture")
    let sum = try! Data(contentsOf: root.appendingPathComponent("one.jpg"))
    lib.make(Making(kind: .resize, size: .percent(50), replace: true), find(lib, "one.jpg")); until { now("one.jpg")?.width == w / 4 && lib.work == nil && lib.waitingWork == 0 }
    check(now("one.jpg")!.id == one.id && now("one.jpg")!.starred && now("one.jpg")!.edited == 0 && lib.count == 4, "replaced, and still the same picture")
    lib.undo(); until { now("one.jpg")?.width == w / 2 }; check((try! Data(contentsOf: root.appendingPathComponent("one.jpg"))) == sum && now("one.jpg")!.edited > 0, "the original and its edits are back")
    lib.make(Making(kind: .convert, encoding: Encoding(format: .heic), replace: true), find(lib, "one.jpg")); until { now("one.heic") != nil && now("one.jpg") == nil && lib.waitingWork == 0 }
    check(now("one.heic")!.id == one.id && now("one.heic")!.starred && lib.count == 4 && now("one.heic")!.width == w / 2 && lib.inAlbum[album] == [one.id], "converted, with its star and album: \(names(lib))")
    lib.undo(); until { now("one.jpg") != nil }; until { now("one.jpg")?.width == w / 2 }; check(now("one.heic") == nil && now("one.jpg")!.id == one.id && now("one.jpg")!.starred && lib.count == 4 && lib.inAlbum[album] == [one.id] && (try! Data(contentsOf: root.appendingPathComponent("one.jpg"))) == sum, "all of it is back: \(names(lib))")
    // The Trash takes the edits along
    lib.trash(find(lib, "one.jpg")); until { now("one.jpg") == nil }; until { !lib.moving }; check(!fm.fileExists(atPath: root.path + "/one.jpg.bamboo"), "nothing is left behind"); lib.undo(); until { now("one.jpg") != nil }; same2(now("one.jpg")!.width, w / 2); check(fm.fileExists(atPath: root.path + "/one.jpg.bamboo"), "and they come back")
    try! "{\"version\":9}".write(toFile: root.path + "/two.jpg.bamboo", atomically: true, encoding: .utf8); news = []; lib.turn(find(lib, "two.jpg"), clockwise: true); until { !news.isEmpty }; check("\(news)".contains("newer Bamboo Pictures"), "told: \(news)")
    lib.stop()
}
private func same2<T: Equatable>(_ a: T, _ b: T, line: Int = #line) { check(a == b, "\(a) is not \(b)", line: line) }
private func throws2(_ f: () throws -> Void) -> Bool { do { try f(); return false } catch { return true } }
