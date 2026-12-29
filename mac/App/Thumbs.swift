import AppKit
import CryptoKit
import ImageIO

/// Small pictures for tiles and large ones for the viewer, from memory, from the disk or from the decoder.
final class Thumbs: @unchecked Sendable {
    final class Ticket: @unchecked Sendable {
        private let lock = NSLock()
        private var gone = false
        var cancelled: Bool { lock.withLock { gone } }
        func cancel() { lock.withLock { gone = true } }
    }
    private struct Job { let ticket: Ticket; let key: String; let path: String; let edited: Bool; let pixels: Int; let large: Bool; let done: @MainActor (CGImage?) -> Void }

    private let reader: ImageReading
    private let folder: URL
    private let small = NSCache<NSString, CGImage>(), big = NSCache<NSString, CGImage>()
    private let lock = NSLock()
    private var waiting: [[Job]] = [[], []]     // tiles, large
    private var working = [0, 0]
    private let most = [6, 2]

    init(folder: URL, reader: ImageReading) {
        self.folder = folder
        self.reader = reader
        small.totalCostLimit = 400 << 20
        big.countLimit = 6
        big.totalCostLimit = 900 << 20
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 20) { [folder] in Self.prune(folder, limit: 2 << 30) }
    }

    /// Few sizes, so that a small change of the tile size does not decode everything again.
    static func step(_ pixels: Double) -> Int { pixels <= 340 ? 320 : pixels <= 700 ? 640 : 1280 }
    private func file(_ key: String) -> URL {
        let name = Insecure.SHA1.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(String(name.prefix(2))).appendingPathComponent(name)
    }
    /// The small pictures of files that have another path now.
    func follow(_ moved: [Library.Moved]) {
        let fm = FileManager.default
        for m in moved {
            var p = m.was
            p.path = m.path
            for pixels in [320, 640, 1280] {
                let old = file(key(m.was, pixels)), now = file(key(p, pixels))
                guard fm.fileExists(atPath: old.path) else { continue }
                try? fm.createDirectory(at: now.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: now)
                try? fm.moveItem(at: old, to: now)
            }
        }
    }
    private func key(_ p: Picture, _ pixels: Int) -> String { "\(pixels)/\(p.modified)/\(p.edited == 0 ? "" : "\(p.edited)/")\(p.bytes)/\(p.path)" }

    func cached(_ p: Picture, _ pixels: Int, large: Bool = false) -> CGImage? { (large ? big : small).object(forKey: key(p, pixels) as NSString) }

    func load(_ p: Picture, _ pixels: Int, large: Bool = false, done: @escaping @MainActor (CGImage?) -> Void) -> Ticket {
        let job = Job(ticket: Ticket(), key: key(p, pixels), path: p.path, edited: p.edited != 0, pixels: pixels, large: large, done: done), lane = large ? 1 : 0
        lock.lock()
        waiting[lane].append(job)
        let start = working[lane] < most[lane]
        if start { working[lane] += 1 }
        lock.unlock()
        if start { DispatchQueue.global(qos: .userInitiated).async { self.work(lane) } }
        return job.ticket
    }

    private func work(_ lane: Int) {
        while true {
            // The newest request goes first: after a fast scroll the visible tiles must not wait for those already gone.
            lock.lock()
            var job = waiting[lane].popLast()
            while let j = job, j.ticket.cancelled { job = waiting[lane].popLast() }
            if job == nil { working[lane] -= 1 }
            lock.unlock()
            guard let job else { return }
            autoreleasepool {
                let image = make(job)
                if let image { (job.large ? big : small).setObject(image, forKey: job.key as NSString, cost: image.bytesPerRow * image.height) }
                DispatchQueue.main.async { if !job.ticket.cancelled { job.done(image) } }
            }
        }
    }

    /// As it looks after its edits.
    private func picture(_ job: Job) -> CGImage? {
        guard job.edited, let edits = try? Edits.read(job.path) else { return reader.image(job.path, pixels: job.pixels, large: job.large) }
        // Most of the picture may be cut away, then more of it has to be read.
        let part = max(0.05, max(edits.crop.w, edits.crop.h) * 0.75)
        guard let image = reader.image(job.path, pixels: min(8192, Int(Double(job.pixels) / part)), large: job.large), let done = Drawing.image(image, edits) else { return nil }
        let most = Double(max(done.width, done.height))
        guard most > Double(job.pixels), let c = CGContext(data: nil, width: max(1, done.width * job.pixels / Int(most)), height: max(1, done.height * job.pixels / Int(most)), bitsPerComponent: 8, bytesPerRow: 0, space: Drawing.p3,
                                                           bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return done }
        c.interpolationQuality = .high
        c.draw(done, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        return c.makeImage()
    }

    private func make(_ job: Job) -> CGImage? {
        if job.large { return picture(job) }
        let file = file(job.key)
        // Only files this app wrote itself, so they are read here and not in the service.
        if let s = CGImageSourceCreateWithURL(file as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) { return i }
        guard let image = picture(job) else { return nil }
        let clear = Self.hasClearPixels(image), out = NSMutableData()
        if let d = CGImageDestinationCreateWithData(out, (clear ? "public.png" : "public.jpeg") as CFString, 1, nil) {
            CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            if CGImageDestinationFinalize(d) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? (out as Data).write(to: file, options: .atomic)
            }
        }
        return image
    }

    private static func hasClearPixels(_ i: CGImage) -> Bool {
        guard let d = i.dataProvider?.data, let p = CFDataGetBytePtr(d) else { return false }
        for y in 0..<i.height {
            let row = p + y * i.bytesPerRow
            for x in 0..<i.width where row[x * 4 + 3] != 255 { return true }
        }
        return false
    }

    static func prune(_ folder: URL, limit: Int) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        var files: [(URL, Int, Date)] = [], sum = 0
        for case let u as URL in all {
            guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
            files.append((u, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast))
            sum += v.fileSize ?? 0
        }
        guard sum > limit else { return }
        for f in files.sorted(by: { $0.2 < $1.2 }) {
            if sum <= limit * 9 / 10 { break }
            if (try? FileManager.default.removeItem(at: f.0)) != nil { sum -= f.1 }
        }
    }
}
