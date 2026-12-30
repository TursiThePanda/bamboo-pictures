import AVFoundation
import Foundation
import ImageIO

// Importing from a card, also with everything that can go wrong with a card and a disk.

/// Something with enough detail that its data are long.
@MainActor func photo(_ url: URL, _ seed: UInt64, type: String = "public.jpeg", progressive: Bool = false, taken: String? = nil) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let w = 640, h = 480
    var x = seed &* 0x9E37_79B9_7F4A_7C15 | 1, bytes = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for c in 0..<w { x ^= x << 13; x ^= x >> 7; x ^= x << 17; let i = (y * w + c) * 4; bytes[i] = UInt8(truncatingIfNeeded: c / 3) &+ UInt8(x & 31); bytes[i + 1] = UInt8(truncatingIfNeeded: y / 2) &+ UInt8(x >> 8 & 31); bytes[i + 2] = UInt8(x >> 16 & 63) } }
    let image = bytes.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()! }
    var how: [CFString: Any] = [:]
    if let taken { how[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken] }
    if progressive { how[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFIsProgressive: true] }
    let d = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
    CGImageDestinationAddImage(d, image, how as CFDictionary)
    precondition(CGImageDestinationFinalize(d))
}
@MainActor func film(_ url: URL, frames: Int = 40, turned: Bool = false, notes: [AVMetadataIdentifier: String] = [:]) {
    try? FileManager.default.removeItem(at: url)
    let w = try! AVAssetWriter(outputURL: url, fileType: url.pathExtension == "mp4" ? .mp4 : .mov)
    let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
    let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
    if turned { i.transform = CGAffineTransform(rotationAngle: .pi / 2) }
    w.metadata = notes.map { k, v in let m = AVMutableMetadataItem(); m.identifier = k; m.value = v as NSString; m.dataType = kCMMetadataBaseDataType_UTF8 as String; return m }
    w.add(i); precondition(w.startWriting()); w.startSession(atSourceTime: .zero)
    var x: UInt64 = 88_172_645_463_325_252
    for n in 0..<frames {
        while !i.isReadyForMoreMediaData { usleep(2000) }
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, a.pixelBufferPool!, &b)
        CVPixelBufferLockBaseAddress(b!, [])
        let p = CVPixelBufferGetBaseAddress(b!)!.assumingMemoryBound(to: UInt8.self)
        for k in 0..<CVPixelBufferGetBytesPerRow(b!) * 240 { if k & 7 == 0 { x ^= x << 13; x ^= x >> 7; x ^= x << 17 }; p[k] = UInt8(truncatingIfNeeded: k / 5 + n * 3) &+ UInt8(x & 63) }
        CVPixelBufferUnlockBaseAddress(b!, [])
        a.append(b!, withPresentationTime: CMTime(value: Int64(n), timescale: 25))
    }
    i.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    w.finishWriting { done.signal() }
    done.wait()
    precondition(w.status == .completed)
}
/// Every path with its size, times and content, to see that nothing at all was changed.
@MainActor func state(_ folder: URL) -> [String: String] {
    var out: [String: String] = [:]
    for case let u as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)! {
        var s = stat(); lstat(u.path, &s)
        out[u.path] = "\(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) \(s.st_mode) \(s.st_mode & S_IFMT == S_IFREG ? Copies.sum(u.path, Int(s.st_size), whole: true) { false } : "")"
    }
    return out
}
final class Heard: @unchecked Sendable {
    private let lock = NSLock(); private var all: [Import.Done] = [], last = Import.Progress()
    func add(_ d: Import.Done) { lock.withLock { all.append(d) } }
    func set(_ p: Import.Progress) { lock.withLock { last = p } }
    var done: [Import.Done] { lock.withLock { all } }
    var progress: Import.Progress { lock.withLock { last } }
}
final class Counter: @unchecked Sendable { private let lock = NSLock(); private var n = 0; func next() -> Int { lock.withLock { n += 1; return n } } }

@MainActor func importTests() {
    let fm = FileManager.default, reader = LocalReader()
    func under(_ u: URL) -> [String] { (fm.enumerator(atPath: u.path)!.allObjects as! [String]).filter { var d: ObjCBool = false; fm.fileExists(atPath: u.path + "/" + $0, isDirectory: &d); return !d.boolValue }.sorted() }
    func change(_ u: URL, _ at: Double, _ n: Int, flip: Bool = false) {
        var d = try! Data(contentsOf: u); let a = Int(Double(d.count) * at)
        if flip { d[a] ^= 0x10 } else { d.replaceSubrange(a..<min(d.count, a + n), with: Data(count: min(n, d.count - a))) }
        try! d.write(to: u)
    }
    func tool(_ a: [String]) -> Int32 { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); p.waitUntilExit(); return p.terminationStatus }
    func health(_ u: URL) -> Health { reader.check(u.path, kind: u.pathExtension.lowercased()) }

    // The check of the data
    do {
        let f = folder("health")
        photo(f.appendingPathComponent("a.jpg"), 1); photo(f.appendingPathComponent("p.jpg"), 2, progressive: true); photo(f.appendingPathComponent("a.png"), 3, type: "public.png")
        photo(f.appendingPathComponent("a.heic"), 4, type: "public.heic"); photo(f.appendingPathComponent("a.tiff"), 5, type: "public.tiff"); film(f.appendingPathComponent("a.mov")); film(f.appendingPathComponent("a.mp4"))
        for n in ["a.jpg", "p.jpg", "a.png", "a.heic", "a.mov", "a.mp4", "a.tiff"] {
            let u = f.appendingPathComponent(n), good = try! Data(contentsOf: u)
            same(health(u), n == "a.tiff" ? .opens : .whole)
            let bad = f.appendingPathComponent("bad." + u.pathExtension)
            for part in [0.3, 0.7, 0.99] { try! good.prefix(Int(Double(good.count) * part)).write(to: bad); check(health(bad) == .damaged, "\(n) cut at \(part)") }
            if n == "a.tiff" { continue }
            for at in [0.4, 0.8] { try! good.write(to: bad); change(bad, at, 6000); check(health(bad) == .damaged, "\(n) with zeros at \(at)") }
        }
        // What some phones and cameras put behind the picture is no damage.
        let u = f.appendingPathComponent("a.jpg"), tail = f.appendingPathComponent("tail.jpg")
        try! (Data(contentsOf: u) + Data(count: 5000)).write(to: tail); same(health(tail), .whole)
        try! (Data(contentsOf: u) + Data(contentsOf: f.appendingPathComponent("a.mp4"))).write(to: tail); same(health(tail), .whole)
        for k in ["jpg", "png", "heic", "mov", "tiff", "cr2"] { let e = f.appendingPathComponent("text." + k); try! Data("this is no picture, whatever its name says".utf8).write(to: e); check(health(e) != .whole, "text as \(k)") }
        try! Data("x".utf8).write(to: f.appendingPathComponent("a.avi")); same(health(f.appendingPathComponent("a.avi")), .unknown)
        // Nonsense must neither crash nor hang.
        var x: UInt64 = 7
        for n in ["a.jpg", "p.jpg", "a.png", "a.heic", "a.tiff"] {
            let good = try! Data(contentsOf: f.appendingPathComponent(n)), bad = f.appendingPathComponent("odd." + (n as NSString).pathExtension)
            for _ in 0..<25 { var d = good; for _ in 0..<6 { x ^= x << 13; x ^= x >> 7; x ^= x << 17; d[Int(x % UInt64(min(3000, d.count)))] = UInt8(truncatingIfNeeded: x >> 32) }; try! d.write(to: bad); _ = health(bad) }
        }
        good += 1
    }

    // A card
    let card = folder("card"), dcim = card.appendingPathComponent("DCIM/100TEST")
    photo(dcim.appendingPathComponent("IMG_1.JPG"), 11, taken: "2026:07:14 09:00:00")
    photo(dcim.appendingPathComponent("IMG_1.PNG"), 12, type: "public.png")         // stands for the raw picture beside it
    photo(dcim.appendingPathComponent("IMG_2.JPG"), 13, taken: "2026:07:15 23:59:00")
    photo(card.appendingPathComponent("DCIM/101TEST/IMG_1.JPG"), 14, taken: "2026:07:14 18:00:00")
    photo(dcim.appendingPathComponent("IMG_3.JPG"), 15, taken: "2026:07:15 12:00:00")
    film(dcim.appendingPathComponent("MVI_4.MP4".lowercased()))
    try! Data("x".utf8).write(to: dcim.appendingPathComponent("MVI_4.THM")); try! Data("x".utf8).write(to: dcim.appendingPathComponent("._IMG_1.JPG"))
    change(dcim.appendingPathComponent("IMG_3.JPG"), 0.5, 8000)     // damaged on the card already
    let then = Date(timeIntervalSince1970: 1_752_570_000)
    for n in under(card) { try! fm.setAttributes([.modificationDate: then], ofItemAtPath: card.path + "/" + n) }
    let before = state(card)
    let found = Import.look(card.path)
    same(found.files.count, 6); same(found.others, ["thm": 1])
    func dated(_ f: [Import.File]) -> [Import.File] { f.map { f in var f = f; if f.video { return f }; let p = Metadata.read(Picture(path: f.path, modified: f.modified, bytes: f.bytes), with: reader); f.taken = p.taken; f.dated = !p.takenFromFile; return f } }
    let files = dated(found.files)

    // Places
    var plan = Import(source: card.path, folder: "/x")
    same(plan.place(ms(2026, 7, 4)), "/x/2026/2026-07-04"); plan.folders = .month; same(plan.place(ms(2026, 7, 4)), "/x/2026/2026-07"); plan.folders = .none; same(plan.place(ms(2026, 7, 4)), "/x")
    plan.folders = .named; plan.name = " ../a/b:c "; same(plan.place(0), "/x/abc"); plan.folders = .dayNamed; plan.name = "Tatry"; same(plan.place(ms(2026, 7, 4)), "/x/2026/2026-07-04 Tatry"); plan.name = ".."; same(plan.place(ms(2026, 7, 4)), "/x/2026/2026-07-04")

    // All of it
    do {
        let to = folder("to"), heard = Heard(), p = Import(source: card.path, folder: to.path)
        let kept = to.appendingPathComponent("2026/2026-07-15/IMG_2.JPG")
        try! fm.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true); try! Data("mine".utf8).write(to: kept)
        let o = p.run(files, with: reader, stop: CopyStop(), each: heard.add, progress: heard.set)
        same(o.done.count, 6); same(o.failed.count, 0); same(o.left, 0); same(o.ended, .finished); same(heard.done.count, 6)
        same(heard.progress, Import.Progress(files: 6, of: 6, bytes: files.reduce(0) { $0 + $1.bytes }, ofBytes: files.reduce(0) { $0 + $1.bytes }))
        let film = "\(Grouping.day(Grouping.wallClock(Int(then.timeIntervalSince1970) * 1000)).iso)/mvi_4.mp4"
        same(under(to), ["2026/2026-07-14/IMG_1 (1).JPG", "2026/2026-07-14/IMG_1.JPG", "2026/2026-07-14/IMG_1.PNG", "2026/2026-07-15/IMG_2 (1).JPG", "2026/2026-07-15/IMG_2.JPG", "2026/2026-07-15/IMG_3.JPG", film.prefix(4) + "/" + film].sorted())
        same(try! String(contentsOf: kept, encoding: .utf8), "mine")
        for d in o.done {
            same(try! Data(contentsOf: URL(fileURLWithPath: d.copy)), try! Data(contentsOf: URL(fileURLWithPath: d.file.path)))
            same(try! fm.attributesOfItem(atPath: d.copy)[.modificationDate] as! Date, then)
            same(d.past.health, d.file.name == "IMG_3.JPG" ? .damaged : .whole)
            same(d.past.whole, Copies.sum(d.copy, d.file.bytes, whole: true) { false }); same(d.past.head, Copies.sum(d.copy, d.file.bytes, whole: false) { false })
        }
        same(state(card), before)

        // The same card again
        let past = o.done.map(\.past)
        var k = Import.known(found.files, past: past, library: [])
        same(k.known.count, 6); same(k.known[dcim.path + "/IMG_3.JPG"], .damaged); same(k.learned.count, 0)
        same(Import.known(found.files, past: [], library: []).known.count, 0)
        // The same size, beginning and even name are not enough when the time is another one.
        let twin = folder("twin").appendingPathComponent("DCIM/IMG_9.JPG")
        try! fm.createDirectory(at: twin.deletingLastPathComponent(), withIntermediateDirectories: true); try! fm.copyItem(at: dcim.appendingPathComponent("IMG_2.JPG"), to: twin)
        k = Import.known(Import.look(temp.path + "/twin").files, past: past, library: []); same(k.known.count, 1)
        change(twin, 0.9, 1, flip: true); k = Import.known(Import.look(temp.path + "/twin").files, past: past, library: []); same(k.known.count, 0)
        // Copied by hand before, so only the library knows it
        k = Import.known(found.files, past: [], library: [(o.done[0].copy, Sum(bytes: o.done[0].file.bytes))]); same(k.known.count, 1); same(k.learned.count, 1); same(k.learned.first?.health, .unknown)
        same(Import.known(found.files, past: k.learned, library: []).known.count, 1)
        // Once more, because the user wants it: beside the first ones
        let n = p.run(files.filter { $0.name == "IMG_1.PNG" || $0.path == dcim.path + "/IMG_1.JPG" }, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(Set(n.done.map { ($0.copy as NSString).lastPathComponent }), ["IMG_1 (2).JPG", "IMG_1 (2).PNG"])
    }

    // What goes wrong
    let two = files.filter { $0.name.hasPrefix("IMG_2") || $0.name.hasPrefix("IMG_1") }
    do {    // The disk writes something else once, and always
        let count = Counter(), to = folder("once")
        @Sendable func hurt(_ p: String) { let h = FileHandle(forWritingAtPath: p)!; try! h.seek(toOffset: 5000); h.write(Data([1, 2, 3, 4, 5, 6, 7, 8])); try! h.close() }
        var o = Import(source: card.path, folder: to.path).run(two, with: reader, stop: CopyStop(), faults: .init(copied: { if count.next() == 1 { hurt($0) } }), each: { _ in }, progress: { _ in })
        same(o.done.count, 4); check(o.done.allSatisfy { fm.contentsEqual(atPath: $0.copy, andPath: $0.file.path) }, "written once more")
        let always = folder("always")
        o = Import(source: card.path, folder: always.path).run(two, with: reader, stop: CopyStop(), faults: .init(copied: hurt), each: { _ in }, progress: { _ in })
        same(o.done.count, 0); same(o.failed.map(\.why), Array(repeating: .differs, count: 4)); same(under(always), [])
    }
    do {    // Somebody takes the name at the last moment
        let to = folder("race")
        let o = Import(source: card.path, folder: to.path, folders: .none).run([files.first { $0.name == "IMG_2.JPG" }!], with: reader, stop: CopyStop(), faults: .init(ready: { try! Data("mine".utf8).write(to: URL(fileURLWithPath: ($0 as NSString).deletingLastPathComponent + "/IMG_2.JPG")) }), each: { _ in }, progress: { _ in })
        same(under(to), ["IMG_2 (1).JPG", "IMG_2.JPG"]); same(o.done.count, 1); same(try! String(contentsOfFile: to.path + "/IMG_2.JPG", encoding: .utf8), "mine")
    }
    do {    // Stopped in the middle
        let to = folder("stopped"), stop = CopyStop(), count = Counter()
        let o = Import(source: card.path, folder: to.path).run(files, with: reader, stop: stop, faults: .init(copied: { _ in if count.next() == 3 { stop.stop() } }), each: { _ in }, progress: { _ in })
        same(o.ended, .stopped); same(o.done.count + o.left, 6); check(o.left >= 4, "\(o.left) left"); same(o.failed.count, 0); same(under(to).count, o.done.count)
    }
    do {    // One file cannot be read; then the card is gone
        let other = folder("pulled"), to = folder("pulled-to")
        for n in 1...5 { photo(other.appendingPathComponent("DCIM/P_\(n).JPG"), UInt64(20 + n), taken: "2026:07:14 09:00:00") }
        let all = Import.look(other.path).files
        try! fm.removeItem(atPath: all[1].path)
        var o = Import(source: other.path, folder: to.path).run(all, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(o.done.count, 4); same(o.failed.map(\.why), [.source]); same(o.ended, .finished)
        let away = folder("pulled-to-2"), count = Counter()
        o = Import(source: other.path, folder: away.path).run(all.filter { fm.fileExists(atPath: $0.path) }, with: reader, stop: CopyStop(), faults: .init(copied: { _ in if count.next() == 2 { try! FileManager.default.removeItem(at: other) } }), each: { _ in }, progress: { _ in })
        same(o.ended, .gone); same(o.failed.count, 0); same(o.done.count + o.left, 4); check(o.left >= 2, "what was not reached is told"); same(under(away).count, o.done.count)
    }
    do {    // No right to write there
        let to = folder("closed"); try! fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: to.path)
        let o = Import(source: card.path, folder: to.path, folders: .none).run(two, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: to.path)
        same(o.done.count, 0); same(o.failed.count, 4); check(o.failed.allSatisfy { if case .disk = $0.why { true } else { false } }, "\(o.failed)")
    }
    do {    // A real small disk that gets full
        let image = temp.appendingPathComponent("small.dmg"), mount = folder("small")
        same(tool(["create", "-size", "4m", "-fs", "MS-DOS", "-volname", "SMALL", image.path]), 0)
        same(tool(["attach", image.path, "-nobrowse", "-mountpoint", mount.path]), 0)
        let big = folder("big")
        for n in 1...12 { photo(big.appendingPathComponent("B_\(n).PNG"), UInt64(40 + n), type: "public.png") }
        let all = Import.look(big.path).files
        check(Import.free(mount.path + "/not/there")! < all.reduce(0) { $0 + $1.bytes }, "too small for them")
        let o = Import(source: big.path, folder: mount.path).run(all, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(o.ended, .full); check(o.done.count > 0 && o.left > 0, "\(o.done.count) done, \(o.left) left"); same(o.failed.count, 0)
        check(o.done.allSatisfy { fm.contentsEqual(atPath: $0.copy, andPath: $0.file.path) }, "those that are there are whole")
        same(under(mount).filter { $0.contains(Import.prefix) }, [])
        same(tool(["detach", mount.path, "-force"]), 0)
    }
    same(state(card), before)
    do {    // Sizes around the pieces that are read at once, and more than one piece
        let from = folder("sizes"), to = folder("sizes-to")
        var x: UInt64 = 99
        for n in [1, 65_535, 65_536, 65_537, 1_048_575, 1_048_576, 1_048_577, 37_000_003] {
            var d = Data(count: n)
            d.withUnsafeMutableBytes { b in for i in 0..<n { if i & 7 == 0 { x ^= x << 13; x ^= x >> 7; x ^= x << 17 }; b[i] = UInt8(truncatingIfNeeded: x >> (UInt64(i & 7) * 8)) } }
            try! d.write(to: from.appendingPathComponent("s\(n).avi"))
        }
        let all = Import.look(from.path).files, o = Import(source: from.path, folder: to.path).run(all, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(all.count, 8); same(o.done.count, 8)
        for d in o.done { check(fm.contentsEqual(atPath: d.copy, andPath: d.file.path), "\(d.file.name) is the same"); same(d.past.head, Copies.sum(d.file.path, d.file.bytes, whole: false) { false }); same(d.past.whole, Copies.sum(d.file.path, d.file.bytes, whole: true) { false }) }
    }
    do {    // A card that was read wrong the first time: the second reading counts. One that never reads the same is refused.
        struct Shaky: ImageReading {
            let base = LocalReader(), card: String, always: Bool, count = Counter()
            func film(_ path: String) throws -> [String: Any]? { try LocalReader().film(path) }
        func properties(_ path: String) throws -> [String: Any]? { try base.properties(path) }
            func image(_ path: String, pixels: Int, large: Bool) -> CGImage? { nil }
            func original(_ path: String, pixels: Int, deep: Bool) -> CGImage? { nil }
            func turn(_ path: String, orientation: Int, to: String) -> Bool { false }
            func write(_ pixels: IOSurface, _ e: Encoding, details path: String, to: String) -> Bool { false }
            func check(_ path: String, kind: String) -> Health {
                if count.next() > 1 { return base.check(path, kind: kind) }
                let h = FileHandle(forWritingAtPath: card)!; h.write(Data([0xFF, 0xD8])); try! h.close()     // the bytes that were read wrong
                return .damaged
            }
        }
        let from = folder("shaky"), to = folder("shaky-to"), u = from.appendingPathComponent("S.JPG")
        photo(u, 77); let right = try! Data(contentsOf: u); var wrong = right; wrong[1] = 0; try! wrong.write(to: u)
        let all = Import.look(from.path).files
        let o = Import(source: from.path, folder: to.path).run(all, with: Shaky(card: u.path, always: false), stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(o.done.count, 1); same(o.done.first?.past.health, .whole); same(o.done.first.map { try! Data(contentsOf: URL(fileURLWithPath: $0.copy)) }, right); same(under(to).count, 1)
        try! wrong.write(to: u)
        let never = folder("shaky-never"), count = Counter()
        let bad = Import(source: from.path, folder: never.path).run(all, with: Shaky(card: u.path, always: true), stop: CopyStop(), faults: .init(copied: { _ in if count.next() == 2 { let h = FileHandle(forWritingAtPath: u.path)!; h.write(Data([1, 2])); try! h.close() } }), each: { _ in }, progress: { _ in })
        same(bad.failed.map(\.why), [.unsteady]); same(under(never), [])
    }
    do {    // Two places at once
        let a = folder("two-a"), b = folder("two-b"), taken = b.appendingPathComponent("2026/2026-07-15/IMG_2.JPG")
        try! fm.createDirectory(at: taken.deletingLastPathComponent(), withIntermediateDirectories: true); try! Data("mine".utf8).write(to: taken)
        var p = Import(source: card.path, folder: a.path); p.second = b.path
        var o = p.run(files, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(o.done.count, 6); same(o.ended, .finished); same(o.failed.count, 0); same(under(a), under(b).filter { !$0.hasSuffix("/IMG_2.JPG") }); check(under(a).contains("2026/2026-07-15/IMG_2 (1).JPG"), "one name in both"); same(try! String(contentsOf: taken, encoding: .utf8), "mine")
        for d in o.done {
            check(fm.contentsEqual(atPath: d.copy, andPath: d.file.path) && fm.contentsEqual(atPath: d.second, andPath: d.file.path), "both are the same: \(d.file.name)"); same(d.copy.dropFirst(a.path.count), d.second.dropFirst(b.path.count))
            same(try! fm.attributesOfItem(atPath: d.second)[.modificationDate] as! Date, then)
        }
        // The second disk writes something else: neither has the file then.
        @Sendable func hurt(_ p: String) { let h = FileHandle(forWritingAtPath: p)!; try! h.seek(toOffset: 5000); h.write(Data([1, 2, 3, 4, 5, 6, 7, 8])); try! h.close() }
        let c = folder("two-c"), bad = folder("two-bad"), under2 = bad.path; p.folder = c.path; p.second = bad.path
        o = p.run(two, with: reader, stop: CopyStop(), faults: .init(copied: { if $0.hasPrefix(under2) { hurt($0) } }), each: { _ in }, progress: { _ in })
        same(o.failed.map(\.why), Array(repeating: .differs, count: 4)); same(under(c), []); same(under(bad), [])
        // No right to write there, and the message says where
        let closed = folder("two-closed"); try! fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: closed.path); p.second = closed.path; p.folders = .none
        o = p.run(two, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in }); try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: closed.path)
        same(o.failed.count, 4); check(o.failed.allSatisfy { if case .disk(let t) = $0.why { t.hasPrefix("two-closed: ") } else { false } }, "\(o.failed)"); same(under(c), []); same(state(card), before)
        // The first place fails at the very end: the file is not told as done.
        let d = folder("two-d"), e = folder("two-e"); p.folder = d.path; p.second = e.path
        o = p.run([files.first { $0.name == "IMG_2.JPG" }!], with: reader, stop: CopyStop(), faults: .init(ready: { unlink($0) }), each: { _ in }, progress: { _ in })
        same(o.done.count, 0); same(o.failed.count, 1); same(under(d), []); check(under(e).allSatisfy { fm.contentsEqual(atPath: e.path + "/" + $0, andPath: dcim.path + "/IMG_2.JPG") }, "what is left is whole")
    }
    for full in [true, false] {     // The second disk gets full, or goes away and leaves an empty folder
        let image = temp.appendingPathComponent("second-\(full).dmg"), mount = folder("second-\(full)"), to = folder("second-to-\(full)"), big = folder("second-from-\(full)"), count = Counter()
        same(tool(["create", "-size", full ? "4m" : "40m", "-fs", "MS-DOS", "-volname", "SECOND", image.path]), 0); same(tool(["attach", image.path, "-nobrowse", "-mountpoint", mount.path]), 0)
        for n in 1...12 { photo(big.appendingPathComponent("B_\(n).PNG"), UInt64(60 + n), type: "public.png") }
        var p = Import(source: big.path, folder: to.path); p.second = mount.path
        let all = Import.look(big.path).files, at = mount.path
        let o = p.run(all, with: reader, stop: CopyStop(), faults: .init(copied: { f in if !full, f.hasPrefix(at), count.next() == 3 {
            let q = Process(); q.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); q.arguments = ["detach", at, "-force"]; q.standardOutput = FileHandle.nullDevice; q.standardError = FileHandle.nullDevice; try! q.run(); q.waitUntilExit()
            try? FileManager.default.createDirectory(atPath: at, withIntermediateDirectories: true)
        } }), each: { _ in }, progress: { _ in })
        same(o.ended, full ? .full : .lost); same(o.at, mount.path); same(o.failed.count, 0); same(o.done.count + o.left, 12); check(o.left > 0, "\(o.left) left"); same(under(to).count, o.done.count)
        if full { check(o.done.count > 0 && o.done.allSatisfy { fm.contentsEqual(atPath: $0.second, andPath: $0.file.path) }, "\(o.done.count) in both"); same(under(mount).count, o.done.count); same(tool(["detach", mount.path, "-force"]), 0) } else { same(under(mount), []) }
    }
    do {    // The first disk goes away while the second copy is made of it
        let image = temp.appendingPathComponent("first.dmg"), mount = folder("first-away"), beside = folder("first-beside"), at = beside.path, home = mount.path, count = Counter()
        same(tool(["create", "-size", "40m", "-fs", "MS-DOS", "-volname", "FIRST", image.path]), 0); same(tool(["attach", image.path, "-nobrowse", "-mountpoint", mount.path]), 0)
        var p = Import(source: card.path, folder: mount.path); p.second = beside.path
        let o = p.run(files, with: reader, stop: CopyStop(), faults: .init(copied: { f in if f.hasPrefix(at), count.next() == 2 {
            let q = Process(); q.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); q.arguments = ["detach", home, "-force"]; q.standardOutput = FileHandle.nullDevice; q.standardError = FileHandle.nullDevice; try! q.run(); q.waitUntilExit()
            try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        } }), each: { _ in }, progress: { _ in })
        same(o.ended, .lost); same(o.at, mount.path); same(o.failed.count, 0); same(o.done.count + o.left, 6); same(under(mount), []); same(under(beside).filter { $0.contains(Import.prefix) }, [])
    }
    do {    // Names by date
        var p = Import(source: card.path, folder: folder("dates").path, folders: .none); p.names = .date
        let o = p.run(files, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in }), film = p.base(files.first { $0.video }!, files.first { $0.video }!.taken)
        same(under(URL(fileURLWithPath: p.folder)), ["2026-07-14 09-00-00.JPG", "2026-07-14 09-00-00.PNG", "2026-07-14 18-00-00.JPG", "2026-07-15 12-00-00.JPG", "2026-07-15 23-59-00.JPG", film + ".mp4"].sorted()); same(o.done.count, 6)
        check(o.done.allSatisfy { $0.past.name == $0.file.name && fm.contentsEqual(atPath: $0.copy, andPath: $0.file.path) }, "the history keeps the first name"); same(Import.known(files, past: o.done.map(\.past), library: []).known.count, 6)
        // Several in one second
        let burst = folder("burst"); for n in 1...4 { photo(burst.appendingPathComponent("B_\(n).JPG"), UInt64(80 + n), taken: "2026:07:14 09:00:00") }
        p = Import(source: burst.path, folder: folder("burst-to").path, folders: .none); p.names = .date; _ = p.run(dated(Import.look(burst.path).files), with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(under(URL(fileURLWithPath: p.folder)), ["2026-07-14 09-00-00 (1).JPG", "2026-07-14 09-00-00 (2).JPG", "2026-07-14 09-00-00 (3).JPG", "2026-07-14 09-00-00.JPG"])
        // A pattern of one's own
        let f = files.first { $0.name == "IMG_2.JPG" }!; p.names = .custom
        for (t, n) in [("{name}_{date}_{time}_{number}", "IMG_2_2026-07-15_23-59-00_2"), ("Trip {counter}", "Trip 007"), ("{date", "{date"), ("{x}{date}", "{x}2026-07-15"), ("../{number}/:", "2"), ("..", "IMG_2"), ("  ", "IMG_2"), ("{{name}}", "{IMG_2}")] { p.pattern = t; same(p.base(f, f.taken, 7), n) }
        p.pattern = "{counter}"; same(p.base(f, f.taken, 7, of: 12_345), "00007"); p.pattern = "{number}"; same(p.base(.init(path: "/a/DSC.JPG", bytes: 1, modified: 0), 0, 4), "004")
        p.pattern = "{name} {date}"; same(p.base(.init(path: "/a/{date}.JPG", bytes: 1, modified: 0), ms(2026, 7, 4)), "{date} 2026-07-04"); p.pattern = String(repeating: "🐼", count: 100); check(p.base(f, f.taken).utf8.count <= 200, "a long one is cut")
        var own = Import(source: card.path, folder: folder("own").path, folders: .none); own.names = .custom; own.pattern = "Trip_{number}"; let r = own.run(files, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(r.done.count, 6); same(under(URL(fileURLWithPath: own.folder)), ["Trip_1 (1).JPG", "Trip_1.JPG", "Trip_1.PNG", "Trip_2.JPG", "Trip_3.JPG", "Trip_4.mp4"]); check(r.done.allSatisfy { fm.contentsEqual(atPath: $0.copy, andPath: $0.file.path) }, "and whole")
        p.names = .date
        same(p.base(files[0], ms(1969, 12, 31) + 3_600_000), "1969-12-31 13-05-00")
    }
    do {    // Many imports where the disk fails at random. A file has its name only when it is the same as the original.
        var x: UInt64 = UInt64(ProcessInfo.processInfo.environment["BAMBOO_SEED"] ?? "") ?? 4242
        for round in 0..<30 {
            let to = folder("random-\(round)"), beside = folder("random2-\(round)"), stop = CopyStop(), roll = Counter()
            x ^= x << 13; x ^= x >> 7; x ^= x << 17
            let seed = x
            var p = Import(source: card.path, folder: to.path, folders: Import.Folders.allCases[round % 5]); if round % 2 == 1 { p.second = beside.path }; if round % 3 == 0 { p.names = .date }
            let o = p.run(files, with: reader, stop: stop, faults: .init(copied: { p in
                let r = (seed >> UInt64(roll.next() * 5 % 59)) & 31
                if r < 8 { let h = FileHandle(forWritingAtPath: p)!; let n = try! h.seekToEnd(); try! h.seek(toOffset: seed % n); h.write(Data([UInt8(r)])); try! h.close() }
                else if r < 11 { truncate(p, off_t(seed % 9000)) } else if r == 11 { unlink(p) } else if r == 12 { stop.stop() }
            }), each: { _ in }, progress: { _ in })
            same(o.done.count + o.failed.count + o.left, 6); same(under(to).count, o.done.count); same(under(beside).count, round % 2 == 1 ? o.done.count : 0)
            for d in o.done { check((d.second.isEmpty || fm.contentsEqual(atPath: d.second, andPath: d.file.path)) && fm.contentsEqual(atPath: d.copy, andPath: d.file.path), "round \(round): \(d.file.name)") }
        }
        same(state(card), before)
    }
    do {    // The app is killed in the middle, as when the power goes
        let from = folder("killed")
        for n in 1...40 { photo(from.appendingPathComponent("DCIM/K_\(n).PNG"), UInt64(100 + n), type: "public.png") }
        let originals = Set(under(from).map { Copies.sum(from.path + "/" + $0, (try! fm.attributesOfItem(atPath: from.path + "/" + $0)[.size]) as! Int, whole: true) { false } })
        var cut = 0
        for round in 0..<12 {
            let to = folder("killed-\(round)"), two = folder("killed2-\(round)"), p = Process()
            p.executableURL = Bundle.main.executableURL; p.environment = ["BAMBOO_COPY_FROM": from.path, "BAMBOO_COPY_TO": to.path, "BAMBOO_COPY_SECOND": round % 2 == 1 ? two.path : ""]
            try! p.run(); usleep(UInt32(60_000 + round * 25_000)); if p.isRunning { kill(p.processIdentifier, SIGKILL) }; p.waitUntilExit()
            let there = under(to), named = there.filter { !$0.contains(Import.prefix) }
            if named.count < 40 { cut += 1 }
            for n in under(two) where !n.contains(Import.prefix) { check(originals.contains(Copies.sum(two.path + "/" + n, (try! fm.attributesOfItem(atPath: two.path + "/" + n)[.size]) as! Int, whole: true) { false }), "\(n) is whole in the second place") }
            if round % 2 == 1 { check(named.allSatisfy { fm.fileExists(atPath: two.path + "/" + $0) }, "nothing is only in the first place") }
            for n in named { check(originals.contains(Copies.sum(to.path + "/" + n, (try! fm.attributesOfItem(atPath: to.path + "/" + n)[.size]) as! Int, whole: true) { false }), "\(n) is whole after the kill") }
        }
        check(cut >= 4, "killed in the middle \(cut) times")
        // What it left goes away with an import a day later, a fresh one stays: it may be of another import that runs.
        let to = folder("left"), rest = to.appendingPathComponent(Import.prefix + "x"); try! Data("x".utf8).write(to: rest)
        _ = Import(source: card.path, folder: to.path, folders: .none).run([files[0]], with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in }); check(fm.fileExists(atPath: rest.path), "a fresh one stays")
    }
    do {    // The library with a card
        let data = folder("card-data"), mine = folder("card-library"), to = mine.appendingPathComponent("Imported").path
        photo(mine.appendingPathComponent("own.jpg"), 500); try! fm.copyItem(at: dcim.appendingPathComponent("IMG_2.JPG"), to: mine.appendingPathComponent("by hand.jpg")); try! fm.createDirectory(atPath: to, withIntermediateDirectories: true)
        let l = Library(data: data, reader: reader)
        l.addFolder(mine); until { l.total == 2 && !l.scanning }
        var said: [String] = [], reports: [Library.Report] = []
        l.onNews = { if case .failed(let t) = $0 { said.append(t) } }; l.onImported = { reports.append($0) }
        l.openCard(card.path, name: "TEST"); until { l.card?.looking == false }
        same(l.count, 6); same(l.total, 2); same(l.card!.files.count, 6); same(l.card!.others, ["thm": 1]); same(l.card!.known, [dcim.path + "/IMG_2.JPG": .unknown]); same(l.selection.count, 5); check(l.card!.files.first { $0.video }?.dated == true, "a video has its own date"); check(l.settings.last != l.scope, "a card is no start")
        // Nothing that is tried changes the card.
        let nowhere = folder("nowhere").path
        l.selectAll(); l.turn(clockwise: true); l.trash(); l.setLook(.init()); l.revert(); for k in [Making.Kind.resize, .convert, .export] { l.make(Making(kind: k, encoding: .init(), replace: false, folder: "")) }
        l.make(Making(kind: .convert, encoding: .init(), replace: true, folder: "")); l.make(Making(kind: .export, encoding: .init(), replace: false, folder: card.path + "/DCIM"))
        var told: String?; l.setEdits(l.picture(0)!, Edits()) { told = $0 }
        same(said.count, 9); check(told != nil, "edits are refused"); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); same(state(card), before); same(l.count, 6)
        // What cannot begin
        l.selectNew(); let files = l.chosenFiles(); same(files.count, 5); same(files.count(where: \.video), 1)
        let plan = Import(source: card.path, folder: to)
        same(l.importProblem(plan, files), nil); check(l.importProblem(plan, []) != nil && l.importProblem(Import(source: card.path, folder: card.path + "/DCIM/new"), files) != nil && l.importProblem(Import(source: card.path, folder: to, folders: .named, name: "/"), files) != nil, "refused before it begins"); _ = nowhere
        l.startImport(plan, files); check(l.importing != nil && l.importProblem(plan, files) != nil, "one at a time"); until(30) { reports.count == 1 }
        let r = reports[0]; same(r.outcome.done.count, 5); same(r.outcome.failed.count, 0); same(r.count(.damaged), 1); same(r.known, 1); same(r.unchosen, 0); check(!r.allSafe, "one is damaged"); same(r.damagedBefore, 0)
        check(l.importProblem(Import(source: card.path, folder: "/Volumes/not there"), files) != nil, "a disk that is away")
        var pair = plan; for bad in ["/Volumes/not there", to, to + "/", mine.path, card.path + "/DCIM"] { pair.second = bad; check(l.importProblem(pair, files) != nil, "no second place: \(bad)") }; pair.second = nowhere; same(l.importProblem(pair, files), nil); check(pair.oneDisk, "both on one disk")
        // Once more to two places and into a new album
        l.startImport(pair, Array(files.filter { !$0.video }.prefix(2)), newAlbum: " Trip "); until(30) { reports.count == 2 && !l.scanning }
        same(reports[1].outcome.done.count, 2); same(under(URL(fileURLWithPath: nowhere)).count, 2); same(l.albums.map(\.name), ["Trip"]); l.scope = "album:\(l.albums[0].id)"; same(l.count, 2); l.selectAll(); l.trash(); until { l.count == 0 }; l.deleteAlbum(l.albums[0].id); l.scope = "device:" + card.path
        same(l.total, 7); check(l.all.contains { isUnder($0.path, to) && $0.length > 0 }, "the video is in the library"); same(l.card!.fresh, 0); same(l.selection.count, 0); same(state(card), before); same(under(URL(fileURLWithPath: to)).count, 5)
        l.closeCard(card.path); same(l.scope, "all"); same(l.count, 7)
        // Turned, moved to the Trash, a new start: the card is still known.
        l.turn(find(l, "IMG_1.JPG"), clockwise: true); until { l.work == nil && l.picture(find(l, "IMG_1.JPG")).map { $0.width < $0.height } ?? false }
        l.stop()
        let again = Library(data: data, reader: reader); again.openCard(card.path, name: "TEST"); until { again.card?.looking == false }
        same(again.card!.fresh, 0); same(again.selection.count, 0); same(again.card!.known[dcim.path + "/IMG_3.JPG"], .damaged); same(again.count, 6)
        again.closeCard(temp.path); same(again.card, nil); same(again.scope, "all"); again.stop()
    }
    do {    // The disk with the copies goes away, and what is left at its place is another disk
        let image = temp.appendingPathComponent("away.dmg"), mount = folder("import-away"), count = Counter()
        same(tool(["create", "-size", "40m", "-fs", "MS-DOS", "-volname", "AWAY", image.path]), 0); same(tool(["attach", image.path, "-nobrowse", "-mountpoint", mount.path]), 0)
        let o = Import(source: card.path, folder: mount.path).run(files, with: reader, stop: CopyStop(), faults: .init(copied: { _ in if count.next() == 3 {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = ["detach", mount.path, "-force"]; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); p.waitUntilExit()
            try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        } }), each: { _ in }, progress: { _ in })
        same(o.ended, .lost); same(o.failed.count, 0); same(o.done.count + o.left, 6); check(o.left >= 3, "\(o.left) left"); same(under(mount), [])
        same(state(card), before)
    }
    do {    // What the summary may say
        func report(_ h: [Health], _ change: (inout Library.Report) -> Void = { _ in }) -> Library.Report {
            var o = Import.Outcome(); let f = files[0]
            o.done = h.map { .init(file: f, copy: "", past: .init(name: "", bytes: 1, modified: 1, head: "", whole: "", place: "", health: $0, when: 0)) }
            var r = Library.Report(card: "C", folder: "", outcome: o); change(&r); return r
        }
        check(report([.whole, .whole]).allSafe && report([], { $0.known = 3 }).allSafe && report([.whole], { $0.others = ["thm": 2, "xml": 1] }).allSafe, "safe")
        for h in [Health.opens, .unknown, .damaged] { check(!report([.whole, h]).allSafe, "\(h) is not safe") }
        check(!report([]).allSafe, "nothing is not safe")
        for (n, c) in [("a stop", { $0.outcome.ended = .stopped }), ("left", { $0.outcome.left = 1 }), ("failed", { $0.outcome.failed = [(files[0], .source)] }), ("not chosen", { $0.unchosen = 1 }), ("a folder", { $0.skipped = 1 }), ("damaged before", { $0.damagedBefore = 1 }), ("another raw", { $0.others = ["pef": 1] }), ("a sound", { $0.others = ["wav": 1] })] as [(String, (inout Library.Report) -> Void)] { check(!report([.whole], c).allSafe, "\(n) is not safe") }
    }
    do {    // A film with sound only
        let u = folder("import-sound").appendingPathComponent("a.m4v"), wav = temp.appendingPathComponent("a.m4a"), format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        do {
            let f = try! AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1]), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
            b.frameLength = 44100; for i in 0..<44100 { b.floatChannelData![0][i] = sin(Float(i) * 0.05) * 0.4 }; try! f.write(from: b)
        }
        try! fm.copyItem(at: wav, to: u); same(health(u), .whole)
    }
    // A share of a network, when there is one to try
    if let share = ProcessInfo.processInfo.environment["BAMBOO_SHARE"] {
        let to = URL(fileURLWithPath: share).appendingPathComponent("import-test-\(UUID().uuidString)")
        let t = Date(), o = Import(source: card.path, folder: to.path).run(files, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in })
        same(o.done.count, 6); same(o.failed.map { "\($0.why)" }, []); check(o.done.allSatisfy { fm.contentsEqual(atPath: $0.copy, andPath: $0.file.path) && (try? fm.attributesOfItem(atPath: $0.copy)[.modificationDate] as? Date) == then }, "the same on the share")
        same(under(to).filter { $0.contains(Import.prefix) }, [])
        print("share: \(o.done.count) files in \(-t.timeIntervalSinceNow) s"); try! fm.removeItem(at: to)
        // The usual pair: a folder of the Mac and one of the share
        let near = folder("share-near"), far = URL(fileURLWithPath: share).appendingPathComponent("bamboo-import-second-\(ProcessInfo.processInfo.processIdentifier)"); try! fm.createDirectory(at: far, withIntermediateDirectories: true); defer { try? fm.removeItem(at: far) }
        var pair = Import(source: card.path, folder: near.path); pair.second = far.path; check(!pair.oneDisk, "two disks")
        let both = pair.run(files, with: reader, stop: CopyStop(), each: { _ in }, progress: { _ in }); same(both.done.count, 6); same(both.ended, .finished); same(under(near), under(far))
        check(both.done.allSatisfy { fm.contentsEqual(atPath: $0.second, andPath: $0.file.path) && fm.contentsEqual(atPath: $0.copy, andPath: $0.file.path) }, "both are the same")
    }
}
