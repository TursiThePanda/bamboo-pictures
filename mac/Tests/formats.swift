import CoreGraphics
import Foundation
import ImageIO

/// Kinds of pictures beside those of cameras and phones, and drawings.
@MainActor func formatTests() {
    let root = folder("formats"), fm = FileManager.default, reader = LocalReader()
    func at(_ n: String) -> URL { root.appendingPathComponent(n) }
    func read(_ n: String) -> Picture { Metadata.read(Scan.fresh(at(n).path, try! at(n).resourceValues(forKeys: Scan.keys)), with: reader) }
    func square(_ w: Int, _ h: Int, _ red: CGFloat) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: red, green: 0.2, blue: 0.2, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); return c.makeImage()!
    }
    func write(_ n: String, _ type: String, _ images: [CGImage]) { let d = CGImageDestinationCreateWithURL(at(n) as CFURL, type as CFString, images.count, nil)!; for i in images { CGImageDestinationAddImage(d, i, nil) }; check(CGImageDestinationFinalize(d), "\(n) is written") }
    func svg(_ n: String, _ size: String, _ inside: String) { try! Data("<?xml version=\"1.0\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\" \(size)>\(inside)</svg>".utf8).write(to: at(n)) }
    /// As the service gives it.
    func image(_ path: String, _ pixels: Int) -> CGImage? {
        guard let s = ImageDecoding.decode(FileHandle(forReadingAtPath: path)!, maxPixels: pixels, fromImageAlways: true)?.0 else { return nil }
        s.lock(options: .readOnly, seed: nil); defer { s.unlock(options: .readOnly, seed: nil) }
        let d = Data(bytes: s.baseAddress, count: s.bytesPerRow * s.height)
        return CGImage(width: s.width, height: s.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s.bytesPerRow, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: CGDataProvider(data: d as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    /// Red, green and blue in the middle.
    func middle(_ i: CGImage?) -> [Int] {
        guard let i, let d = i.dataProvider?.data as Data? else { return [] }
        let o = i.height / 2 * i.bytesPerRow + i.width / 2 * 4; return [Int(d[o + 2]), Int(d[o + 1]), Int(d[o])]
    }

    do {    // A file on a server is read whole, to the last byte
        let u = root.appendingPathComponent("whole.bin"); var d = Data((0..<(9 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }); d[0] = 0xFF; try! d.write(to: u)
        func fetch(_ local: Bool = true, _ most: Int = 64 << 20) -> Data? { ImageDecoding.fetch(FileHandle(forReadingAtPath: u.path)!, local: local, most: most) }
        check(fetch() == d, "the same bytes"); check(fetch(false) == nil, "a file of this disk is mapped"); check(fetch(true, 1 << 20) == nil, "a very large one too")
        for h in [[0x49, 0x49, 0x2A, 0], [0x4D, 0x4D, 0, 0x2A]] as [[UInt8]] { d.replaceSubrange(0..<4, with: h); try! d.write(to: u); check(fetch() == nil, "and a raw one") }
        try! Data([1, 2]).write(to: u); check(fetch() == nil, "too short"); try! fm.removeItem(at: u)
    }
    same(Metadata.raw, FileCheck.raw); check(Metadata.drawings.isDisjoint(with: Metadata.suffixes) && Metadata.kinds(drawings: true).isSuperset(of: Metadata.suffixes), "drawings are apart")
    for (n, type) in [("a.psd", "com.adobe.photoshop-image"), ("b.jp2", "public.jpeg-2000"), ("c.tga", "com.truevision.tga-image"), ("d.exr", "com.ilm.openexr-image"), ("e.jfif", "public.jpeg"), ("f.hif", "public.heic")] {
        write(n, type, [square(120, 80, 1)])
        let p = read(n), m = middle(image(p.path, 60)); same([p.width, p.height], [120, 80]); check(p.readable && p.editable && m.count == 3 && m[0] > 200 && m[1] < 120, "\(n) \(m)")
        check(reader.check(p.path, kind: at(n).pathExtension) != .damaged, "\(n) is not called damaged")
    }
    same(read("e.jfif").kind, "jpg"); same(read("f.hif").kind, "heic")

    // The largest of an icon
    write("g.ico", "com.microsoft.ico", [square(16, 16, 0), square(64, 64, 1), square(32, 32, 0)]); write("h.icns", "com.apple.icns", [square(16, 16, 0), square(128, 128, 1)])
    for (n, s) in [("g.ico", 64), ("h.icns", 128)] { let p = read(n), m = middle(image(p.path, 200)); same([p.width, p.height], [s, s]); check(m.first ?? 0 > 200, "the largest of \(n): \(m)") }

    // Drawings
    svg("i.svg", "width=\"24\" height=\"12\"", "<rect width=\"24\" height=\"12\" fill=\"#f00\"/>"); svg("j.svg", "viewBox=\"0 0 30 60\"", "<circle cx=\"2\" cy=\"2\" r=\"1\"/>")
    let i = read("i.svg"), j = read("j.svg"); same([i.width, i.height, j.width, j.height], [24, 12, 30, 60]); check(i.readable && i.vector && !i.editable, "a drawing")
    let large = image(i.path, 2000); same(large.map { [$0.width, $0.height] }, [2000, 1000]); check(middle(large).first ?? 0 > 200, "drawn large: \(middle(large))"); same(middle(image(j.path, 100)), [255, 255, 255])
    // An edge stays an edge however large it is drawn
    svg("k.svg", "width=\"10\" height=\"10\"", "<rect width=\"5\" height=\"10\"/>")
    if let k = image(at("k.svg").path, 1000), let d = k.dataProvider?.data as Data? { let row = (0..<1000).map { d[500 * k.bytesPerRow + $0 * 4] }; check(row.count { $0 > 10 && $0 < 245 } <= 2 && row[490] < 10 && row[510] > 245, "sharp") } else { check(false, "k.svg") }
    // Up is up
    svg("l.svg", "width=\"10\" height=\"10\"", "<rect width=\"10\" height=\"5\" fill=\"#f00\"/>")
    if let k = image(at("l.svg").path, 100), let d = k.dataProvider?.data as Data? { check(d[20 * k.bytesPerRow + 200 + 1] < 120 && d[80 * k.bytesPerRow + 200 + 1] > 240, "not upside down") }
    for (n, t) in [("bad1.svg", "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"20\"><rect wid"), ("bad2.svg", "text"), ("bad3.svg", "%PDF-1.4 no drawing")] { try! Data(t.utf8).write(to: at(n)); check(!read(n).readable && image(at(n).path, 100) == nil, "\(n) cannot be read"); try! fm.removeItem(at: at(n)) }

    // In the library only when asked for
    let all = 12, without = 6, before = state(root), l = Library(data: folder("formats-data"), reader: reader); l.addFolder(root); until { !l.scanning && l.total == without }
    l.setDrawings(true); until { !l.scanning && l.total == all }
    var said: [String] = []; l.onNews = { if case .failed(let t) = $0 { said.append(t) } }
    let n = find(l, "i.svg"); l.star(n); let a = l.createAlbum("Drawn", parent: 0); l.addToAlbum(a, n); same(l.starredCount, 1)
    l.turn(n, clockwise: true); same(said, ["Vector images cannot be edited"]); var why: String?; l.setEdits(l.picture(n)!, Edits()) { why = $0 }; same(why, "Vector images cannot be edited")
    l.setDrawings(false); until { !l.scanning && l.total == without }; same(l.starredCount, 0)
    l.setDrawings(true); until { !l.scanning && l.total == all }; same(l.starredCount, 1); same(l.albumTree.first { $0.album == a }?.count, 1); check(state(root) == before, "the files are as they were")
    // Opened from the system it is shown either way
    l.setDrawings(false); until { !l.scanning && l.total == without }; l.open(at("i.svg")); until { l.count > 0 && (0..<l.count).contains { l.picture($0)?.name == "i.svg" } }; same(l.total, without)
    // On a card they are told as other files
    same(Import.look(root.path).files.count, without); same(Import.look(root.path).others["svg"], 4); same(Import.look(root.path, Metadata.kinds(drawings: true)).files.count, all)
    l.stop()
}
