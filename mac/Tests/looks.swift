import CoreGraphics
import CoreImage
import Foundation

/// A picture from a function of the place, 0 to 1 in sRGB.
private func drawn(_ w: Int, _ h: Int, _ f: (Int, Int) -> (Double, Double, Double)) -> CGImage {
    var b = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w { let c = f(x, y), i = (y * w + x) * 4; b[i] = UInt8(min(255, max(0, c.0 * 255)).rounded()); b[i + 1] = UInt8(min(255, max(0, c.1 * 255)).rounded()); b[i + 2] = UInt8(min(255, max(0, c.2 * 255)).rounded()) } }
    return CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Drawing.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
}
private func bytes(_ i: CGImage, _ space: CGColorSpace = Drawing.srgb) -> [Double] {
    var b = [UInt8](repeating: 0, count: i.width * i.height * 4)
    CGContext(data: &b, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    return b.map { Double($0) / 255 }
}
private func at(_ b: [Double], _ w: Int, _ x: Int, _ y: Int) -> (Double, Double, Double) { let i = (y * w + x) * 4; return (b[i], b[i + 1], b[i + 2]) }

@MainActor func moreTests(_ ramp: CGImage, _ grey: CGImage) {
    typealias Look = Edits.Look
    func edited(_ i: CGImage, _ f: (inout Look) -> Void) -> [Double] { var e = Edits(); f(&e.look); return bytes(Drawing.image(i, e)!) }
    let w = ramp.width, h = ramp.height
    // Curves
    for p in [[(0.0, 0.0), (0.25, 0.1), (0.75, 0.9), (1.0, 1.0)], [(0.1, 0.0), (0.2, 0.9), (0.21, 0.91), (0.9, 1)], [(0, 1), (1, 0)]] {
        let points = p.map { Look.Point(x: $0.0, y: $0.1) }, f = Look.Curves.line(points), up = points[0].y < points.last!.y
        check(points.allSatisfy { abs(f($0.x) - $0.y) < 1e-9 }, "the line goes through its points")
        let v = (0...500).map { f(Double($0) / 500) }; check(zip(v, v.dropFirst()).allSatisfy { up ? $0 <= $1 + 1e-9 : $0 >= $1 - 1e-9 } && v.allSatisfy { $0 >= 0 && $0 <= 1 }, "and does not swing over them: \(p)")
    }
    check(Look.Curves.sane([.init(x: 1, y: 1), .init(x: 0, y: 0), .init(x: 0.5, y: 0.5)]).isEmpty && Look.Curves.sane([.init(x: 0.5, y: 0)]).isEmpty, "a straight line is nothing")
    check(Look.Curves.sane([.init(x: 0.5, y: 9), .init(x: 0.501, y: 0), .init(x: .nan, y: 0), .init(x: -1, y: 0)]) == [.init(x: 0, y: 0), .init(x: 0.5, y: 1)], "what is out of place is put right")
    do { let c = edited(grey) { $0.curves.all = [.init(x: 0, y: 0), .init(x: 0.5, y: 0.7), .init(x: 1, y: 1)] }; check(abs(c[0] - 0.7) < 0.01 && abs(c[1] - 0.7) < 0.01, "the curve lifts the middle: \(c[0])")
        let r = edited(grey) { $0.curves.red = [.init(x: 0, y: 0), .init(x: 0.5, y: 0.7), .init(x: 1, y: 1)] }; check(r[0] > 0.6 && abs(r[2] - 0.5) < 0.02, "one colour alone: \(r[0]) \(r[2])") }

    // Single colours
    for n in 0..<3600 { let (a, b, t) = Look.shares(Double(n) / 10); check(a != b && t >= 0 && t <= 1, "two neighbours share a colour") }
    for (k, hue) in Look.hues.enumerated() { let (a, _, t) = Look.shares(hue); check(a == k && t < 1e-9, "a colour is its own: \(hue)") }
    do { var l = Look(); l.vibrance = 1e-9; for (r, g, b) in [(0.0, 0.0, 0.0), (1, 1, 1), (0.2, 0.2, 0.2), (0.9, 0.1, 0.05), (0.02, 0.5, 0.9), (1, 0, 0), (0, 1, 0), (0, 0, 1)] { let c = l.shaded(r, g, b); check(abs(c.0 - r) + abs(c.1 - g) + abs(c.2 - b) < 0.004, "there and back: \(r) \(g) \(b) \(c)") } }
    do {
        // In its own colours: in sRGB one step near black can be ten.
        var e = Edits(); let plain = bytes(Drawing.image(ramp, e)!, Drawing.p3); e.look.vibrance = 0.001; let nearly = bytes(Drawing.image(ramp, e)!, Drawing.p3); check(zip(plain, nearly).allSatisfy { abs($0 - $1) < 0.012 }, "the cube itself changes nothing: \(zip(plain, nearly).map { abs($0 - $1) }.max()!)")
        let colours = drawn(80, 10) { x, _ in [(0.8, 0.15, 0.1), (0.2, 0.4, 0.85), (0.5, 0.5, 0.5), (0.25, 0.65, 0.2)][x / 20] }, was = bytes(colours)
        var shades = [Look.Shade](repeating: .init(), count: 8); shades[5].lightness = -80
        let dark = edited(colours) { $0.shades = shades }, b0 = at(was, 80, 30, 5), b1 = at(dark, 80, 30, 5), r0 = at(was, 80, 10, 5), r1 = at(dark, 80, 10, 5), g1 = at(dark, 80, 50, 5)
        check(b1.2 < b0.2 - 0.1 && abs(r0.0 - r1.0) < 0.02 && abs(g1.0 - 0.5) < 0.01, "only the blue gets darker: \(b0) \(b1) \(r1)")
        shades[5] = .init(saturation: -100); let pale = at(edited(colours) { $0.shades = shades }, 80, 30, 5); check(abs(pale.0 - pale.2) < 0.12, "or loses its colour: \(pale)")
        shades[5] = .init(hue: 100); let moved = at(edited(colours) { $0.shades = shades }, 80, 30, 5); check(moved.0 > b0.0 + 0.03, "or goes to purple: \(moved)")
        let m = edited(colours) { $0.mono = true }; for x in [10, 30, 50, 70] { let c = at(m, 80, x, 5); check(abs(c.0 - c.1) < 0.01 && abs(c.1 - c.2) < 0.01, "black and white: \(c)") }
        shades[5] = .init(lightness: 90); let sky = at(edited(colours) { $0.mono = true; $0.shades = shades }, 80, 30, 5); check(sky.0 > at(m, 80, 30, 5).0 + 0.05, "with the colours as its mixer")
        let pales = drawn(40, 10) { x, _ in x < 20 ? (0.5, 0.55, 0.62) : (0.1, 0.2, 0.95) }, p0 = bytes(pales), p1 = edited(pales) { $0.vibrance = 80 }
        func spread(_ b: [Double], _ x: Int) -> Double { let c = at(b, 40, x, 5); return max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }
        check(spread(p1, 10) / spread(p0, 10) > 1.3 && spread(p1, 30) / spread(p0, 30) < 1.1, "vibrance is for pale colours: \(spread(p1, 10) / spread(p0, 10)) \(spread(p1, 30) / spread(p0, 30))")
    }
    // Grey: any cast within reach is gone
    for (r, g, b) in [(0.62, 0.5, 0.4), (0.6, 0.5, 0.4), (0.35, 0.4, 0.5), (0.45, 0.5, 0.45)] {
        let cast = drawn(400, 200) { x, _ in x < 200 ? (r, g, b) : (0.9, 0.2, 0.2) }, c = Drawing.colour(cast, Edits(), at: CGPoint(x: 0.25, y: 0.5))
        guard let t = Look.balance(c.0, c.1, c.2) else { check(false, "it can be told"); continue }
        let o = at(edited(cast) { $0.warmth = t.warmth; $0.tint = t.tint }, 400, 100, 100); check(max(o.0, o.1, o.2) - min(o.0, o.1, o.2) < 0.015, "grey: \(o) by \(t)")
    }
    do { var e = Edits(); e.turns = 1; e.crop = Part(x: 0.5, y: 0, w: 0.5, h: 1); let c = Drawing.colour(ramp, e, at: CGPoint(x: 0.5, y: 0.5)), o = e.origin(CGPoint(x: 0.5, y: 0.5), CGSize(width: w, height: h)); check(abs(Look.encoded(c.1) - o.y) < 0.12 && Look.balance(0, 0, 0) == nil && Look.balance(1, 1, 1) == nil, "the place is right in a turned picture: \(c) \(o)") }
    // Places
    do {
        var seed: UInt64 = 7; func noise() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) - 0.5 }
        let rough = drawn(400, 300) { x, _ in let v = x < 200 ? 0.3 : 0.7; return (v + noise() * 0.12, v + noise() * 0.12, v + noise() * 0.12) }
        // A small picture stands for a cut of a large one: `original` says how large.
        func cleaned(_ n: Double) -> [Double] { var l = Look(); l.noise = n; let a = CGRect(x: 0, y: 0, width: 400, height: 300); return bytes(Drawing.context.createCGImage(l.apply(CIImage(cgImage: rough), a, CGSize(width: 5000, height: 3000)), from: a, format: .BGRA8, colorSpace: Drawing.p3)!) }
        func wild(_ b: [Double]) -> Double { let v = (20..<180).flatMap { x in (20..<280).map { at(b, 400, x, $0).1 } }, m = v.reduce(0, +) / Double(v.count); return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot() }
        let a = cleaned(0), b = cleaned(80); check(wild(b) < wild(a) * 0.5, "less noise: \(wild(a)) \(wild(b))"); check(at(b, 400, 206, 150).1 - at(b, 400, 193, 150).1 > 0.33, "and the edge stays")
    }
    do {
        let hazy = drawn(400, 300) { x, y in let v = (x / 25 + y / 25) % 2 == 0 ? 0.45 : 0.7; return (v, v, v + 0.03) }, a = bytes(hazy), b = edited(hazy) { $0.dehaze = 80 }, c = edited(hazy) { $0.dehaze = -80 }
        func apart(_ b: [Double]) -> Double { abs(at(b, 400, 212, 162).1 - at(b, 400, 187, 162).1) }
        check(apart(b) > apart(a) * 1.15 && apart(c) < apart(a) * 0.8, "haze goes and comes: \(apart(a)) \(apart(b)) \(apart(c))")
        let k = edited(hazy) { $0.clarity = 80 }, s = edited(hazy) { $0.clarity = -80 }; check(apart(k) > apart(a) * 1.05 && apart(s) < apart(a) * 0.95, "clarity: \(apart(a)) \(apart(k)) \(apart(s))")
        let flat = edited(grey) { $0.clarity = 100 }; check(abs(flat[0] - 0.5) < 0.01, "an even place stays: \(flat[0])")
    }
    do { let v = edited(grey) { $0.vignette = -100 }, n = grey.width; check(at(v, n, 1, 1).0 < 0.35 && abs(at(v, n, n / 2, n / 2).0 - 0.5) < 0.01 && abs(at(v, n, 1, 1).0 - at(v, n, n - 2, n - 2).0) < 0.02, "dark corners: \(at(v, n, 1, 1))") }
    // A small copy looks like the large one
    do {
        let big = drawn(1600, 1000) { x, y in let v = 0.5 + 0.3 * sin(Double(x) / 90) * cos(Double(y) / 70); return (v, v * 0.9, v * 0.7) }, small = drawn(400, 250) { x, y in let v = 0.5 + 0.3 * sin(Double(x) * 4 / 90) * cos(Double(y) * 4 / 70); return (v, v * 0.9, v * 0.7) }
        func all(_ l: inout Look) { l.clarity = 60; l.dehaze = 40; l.vignette = -50; l.vibrance = 30; l.noise = 20 }
        let a = edited(big, all), b = edited(small, all); for (x, y) in [(50, 50), (200, 125), (333, 61), (390, 240)] { let p = at(a, 1600, x * 4, y * 4), q = at(b, 400, x, y); check(abs(p.0 - q.0) + abs(p.1 - q.1) + abs(p.2 - q.2) < 0.05, "small as large at \(x) \(y): \(p) \(q)") }
    }
    // Written down
    let coder = JSONEncoder(); func json(_ e: Edits) -> [String: Any] { try! JSONSerialization.jsonObject(with: coder.encode(e)) as! [String: Any] }
    var e = Edits(); e.look.exposure = 1; check(json(e)["version"] as? Int == 1 && (json(e)["look"] as! [String: Any]).count == 8, "an old edit stays version 1: \(json(e))")
    e.look.mono = true; e.look.vibrance = 5; e.look.curves.blue = [.init(x: 0, y: 0.2), .init(x: 1, y: 1)]; e.look.shades = [.init(hue: 3)] + [Look.Shade](repeating: .init(), count: 7); e.look.noise = 9
    check(json(e)["version"] as? Int == 2 && (try! JSONDecoder().decode(Edits.self, from: coder.encode(e))) == e, "a new one is version 2 and comes back the same")
    let odd = try! JSONDecoder().decode(Edits.self, from: Data(#"{"version":2,"look":{"noise":-5,"vibrance":900,"shades":[{"hue":1,"saturation":0,"lightness":0}],"curves":{"all":[{"x":0.5,"y":0.5}]}}}"#.utf8)).look
    check(odd.noise == 0 && odd.vibrance == 100 && odd.shades.isEmpty && odd.curves == .init(), "odd values: \(odd)")
    do { let c = Drawing.histogram(grey); check(c.count == 1024 && c[0..<256].reduce(0, +) == 1600 && c[256..<512].reduce(0, +) == 1600 && c[126...130].reduce(0, +) == 1600, "the histogram counts every point") }
}

/// What the details tell of a file.
@MainActor func factTests() {
    func f(_ exif: [String: Any] = [:], _ gps: [String: Any] = [:], _ more: [String: Any] = [:], _ e: Edits? = nil) -> Facts { Facts(["{Exif}": exif, "{GPS}": gps].merging(more) { $1 }, edits: e) }
    check(f(["FNumber": 2.8, "ExposureTime": 0.004, "ISOSpeedRatings": [200], "FocalLength": 35.0]).exposure == "f/2.8 · 1/250 s · ISO 200 · 35 mm", "in one line: \(f(["FNumber": 2.8, "ExposureTime": 0.004]).exposure)")
    for (t, s) in [(0.5, "0.5 s"), (30.0, "30 s"), (1.0 / 3, "0.3 s"), (0.25, "1/4 s"), (1.0 / 8000, "1/8000 s")] { check(Facts.time(t) == s, "\(t): \(Facts.time(t))") }
    check(f(["ExposureBiasValue": -0.6666]).correction == "−0.7 EV" && f(["ExposureBiasValue": 1]).correction == "+1 EV" && f(["ExposureBiasValue": 0]).correction == "", "correction only when there is one")
    check(f(["Flash": 1]).flash && f(["Flash": 25]).flash && !f(["Flash": 16]).flash, "the flash")
    check(f([:], ["Latitude": 33.8, "LatitudeRef": "S", "Longitude": 70.5, "LongitudeRef": "W"]).placeText == "33.8000° S, 70.5000° W", "south and west")
    for g in [["Latitude": 0.0, "Longitude": 0.0], ["Latitude": 95.0, "Longitude": 10.0], ["Latitude": 10.0], ["Latitude": Double.nan, "Longitude": 1.0]] as [[String: Any]] { check(f([:], g).place == nil, "no place: \(g)") }
    check(f([:], [:], ["ProfileName": "sRGB IEC61966-2.1", "Depth": 8]).colours == "" && f([:], [:], ["ProfileName": "Display P3", "Depth": 8]).colours.hasPrefix("Display P3"), "only colours worth telling")
    check(f(["FNumber": "x", "ExposureTime": -1, "ISOSpeedRatings": [], "LensModel": 5, "Flash": Double.infinity, "ExposureBiasValue": 1e300]).empty && Facts().empty, "nonsense says nothing")
    var e = Edits(); check(f([:], [:], [:], e).done.isEmpty, "not edited"); e.look.mono = true; e.angle = 2; e.turns = 1; e.covers = [Edits.Cover(part: Part(x: 0, y: 0, w: 0.1, h: 0.1))]; check(f([:], [:], [:], e).done == [.look, .crop, .turn, .cover], "what was changed")
}

/// Places: from a video's text, their groups on the map, and what the library keeps of them.
@MainActor func placeTests() {
    for (s, p) in [("+50.0875+014.4213+200.5/", (50.0875, 14.4213)), ("-33.86+151.21/", (-33.86, 151.21)), ("+01.5-000.25", (1.5, -0.25))] { let r = Spot.iso(s); check(r?.0 == p.0 && r?.1 == p.1, "\(s): \(String(describing: r))") }
    for s in ["", "50.1,14.4", "+99.0+010.0/", "+10.0+190.0/", "+00.0+000.0/", "+10.0+20.0x"] { check(Spot.iso(s) == nil, "no place: \(s)") }
    do { let s = Spot(latitude: 0, longitude: 0), n = Spot(latitude: 85, longitude: 180), p = Spot(latitude: 90, longitude: -180); check(abs(s.x - 0.5) < 1e-12 && abs(s.y - 0.5) < 1e-12 && n.x == 1 && n.y < 0.01 && p.x == 0 && p.y >= 0, "on the map of the world") }
    var seed: UInt64 = 3; func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
    var points: [(id: Int, x: Double, y: Double)] = []
    for i in 1...20_000 { let a = random(), b = random(); if i % 3 == 0 { points.append((i, a, b)) } else { points.append((i, 0.54 + a * 0.001, 0.34 + b * 0.001)) } }
    for scale in [1000.0, 40_000, 2e6, 3e8] {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1), view = scale == 1000 ? whole : CGRect(x: 0.5402, y: 0.3402, width: 1200 / scale, height: 800 / scale), g = SpotGroup.make(points, in: view, scale: scale)
        let ids = g.flatMap(\.ids); check(Set(ids).count == ids.count, "none twice"); if scale == 1000 { check(ids.count == points.count, "and none lost") }
        check(Set(points.filter { view.contains(CGPoint(x: $0.x, y: $0.y)) }.map(\.id)).isSubset(of: Set(ids)), "all that is in view at \(scale)"); check(Set(g.map(\.key)).count == g.count && g.count < 700, "a screen of them: \(g.count)")
        check(g.allSatisfy { $0.ids == $0.ids.sorted() }, "the newest is on top")
        let moved = SpotGroup.make(points, in: view.offsetBy(dx: 20 / scale, dy: 0), scale: scale); check(Double(Set(g.map(\.key)).intersection(moved.map(\.key)).count) > Double(g.count) * 0.8 || g.count < 5, "a small move leaves most: \(g.count)")
    }
    do { let g = SpotGroup.make([(1, 0.5, 0.5), (2, 0.5, 0.5), (3, 0.5000001, 0.5)], in: CGRect(x: 0, y: 0, width: 1, height: 1), scale: 500); check(g.count == 1 && g[0].ids == [1, 2, 3] && g[0].tight, "one spot"); check(SpotGroup.make([], in: .zero, scale: 1).isEmpty, "nothing") }
    // Kept in the library, read once, and again when the file is another
    let pics = folder("places/pics"), data = folder("places/data")
    func put(_ n: String, _ gps: (Double, Double)?, _ w: Int = 40) {
        let i = drawn(w, 30) { x, _ in (Double(x) / Double(w), 0.5, 0.2) }, d = CGImageDestinationCreateWithURL(pics.appendingPathComponent(n) as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, i, gps.map { [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: abs($0.0), kCGImagePropertyGPSLatitudeRef: $0.0 < 0 ? "S" : "N", kCGImagePropertyGPSLongitude: abs($0.1), kCGImagePropertyGPSLongitudeRef: $0.1 < 0 ? "W" : "E"] as [CFString: Any]] as CFDictionary }); CGImageDestinationFinalize(d)
    }
    put("a.jpg", (50.0875, 14.4213)); put("b.jpg", (-33.86, -70.5)); put("c.jpg", nil)
    do {
        let l = Library(data: data, reader: LocalReader()); l.addFolder(pics); until { !l.scanning && l.total == 3 }
        check(l.spots.isEmpty, "not read before the map is opened"); l.lookForPlaces(); until { l.placesToRead == 0 && l.spots.count == 3 }
        check(l.placed.count == 2 && l.spots.values.filter(\.known).contains { abs($0.latitude + 33.86) < 1e-4 && abs($0.longitude + 70.5) < 1e-4 }, "two have a place: \(l.spots)"); l.lookForPlaces(); check(l.placesToRead == 0, "nothing is read twice")
    }
    do {
        let l = Library(data: data, reader: LocalReader()); until { !l.scanning }; check(l.placed.count == 2 && l.spots.count == 3, "kept on the disk")
        put("a.jpg", nil, 60); l.rescan(); until { !l.scanning && l.known(l.all.first { $0.name == "a.jpg" }!.id)!.width == 60 }; check(l.placed.count == 1, "the old place of a changed file does not count"); l.lookForPlaces(); until { l.placesToRead == 0 }; check(l.placed.count == 1 && l.spots.count == 3, "read again")
    }
}

/// What stays on the Mac after the app was removed: nothing of it, and everything that is not its own.
@MainActor func leftoverTests() {
    let fm = FileManager.default, top = temp.appendingPathComponent("left over's"), home = top.appendingPathComponent("Library"), id = "cz.red-panda.bamboo-pictures.leftovers"
    func put(_ p: String, _ n: Int = 10) { let u = top.appendingPathComponent(p); try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! Data(repeating: 1, count: n).write(to: u) }
    func there(_ p: String) -> Bool { fm.fileExists(atPath: top.appendingPathComponent(p).path) }
    let own = ["Data/library.sqlite", "Data/library.sqlite-wal", "Data/settings.json", "Data/albums.json", "Data/albums-2026-12-29.json"]
    let kept = ["Library/Caches/\(id)/ab/one", "Library/Caches/\(id)/Cache.db", "Library/HTTPStorages/\(id)/x", "Library/HTTPStorages/\(id).binarycookies", "Library/Preferences/\(id).plist"]
    let others = ["Library/Caches/\(id).other/x", "Library/Preferences/\(id).other.plist", "Photos/a.jpg", "Photos/a.jpg.bamboo"]
    let data = top.appendingPathComponent("Data"), thumbs = home.appendingPathComponent("Caches/\(id)"), bin = top.appendingPathComponent("trash.sh")
    for foreign in [false, true] {
        (own + kept + others).forEach { put($0) }
        if foreign { put("Data/my notes.txt") }
        try! Data("#!/bin/sh\nmkdir -p '\(top.path.replacingOccurrences(of: "'", with: "'\\''"))/bin' && mv \"$1\" '\(top.path.replacingOccurrences(of: "'", with: "'\\''"))/bin/'\n".utf8).write(to: bin); try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        let p = Leftovers.plan(data: data, thumbs: thumbs, home: home, id: id)
        check(p.trash.map(\.path) == (foreign ? own.map { top.appendingPathComponent($0).path }.sorted() : [data.path]), "the library goes to the Trash: \(p.trash)")
        let waits = Process(); waits.executableURL = URL(fileURLWithPath: "/bin/sleep"); waits.arguments = ["1"]; try! waits.run()
        let r = try! Leftovers.remove(p, id: id, after: waits.processIdentifier, trash: bin.path)
        usleep(300_000); check(own.allSatisfy(there) && kept.allSatisfy(there), "nothing is removed while the app runs")
        waits.waitUntilExit(); r.waitUntilExit()
        check(!own.contains(where: there) && !kept.contains(where: there) && !there("Library/Caches/\(id)"), "nothing of the app stays")
        check(others.allSatisfy(there) && there("Data/my notes.txt") == foreign, "what is not its own stays")
        check(there(foreign ? "bin/library.sqlite" : "bin/Data/library.sqlite"), "and the library can be taken back")
        try? fm.removeItem(at: top.appendingPathComponent("bin"))
    }
    check(Leftovers.plan(data: data, thumbs: thumbs, home: home, id: "").delete.isEmpty && Leftovers.plan(data: data, thumbs: thumbs, home: home, id: "../a.b").delete.isEmpty, "never without a proper id")
    put("Size/a", 5000); put("Size/in/b", 9000); let n = Leftovers.bytes([top.appendingPathComponent("Size")]); check(n >= 14_000 && n < 40_000 && Leftovers.bytes([top.appendingPathComponent("none")]) == 0, "the size on the disk: \(n)")
    try? fm.removeItem(at: top)
}
