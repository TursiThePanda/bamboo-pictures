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
    private struct Job { let ticket: Ticket; let key: String; let path: String; let edited: Bool; let pixels: Int; let large: Bool; let done: @MainActor (CGImage?) -> Void; var date: Date? }

    private let reader: ImageReading
    let folder: URL
    private let small = NSCache<NSString, CGImage>(), big = NSCache<NSString, CGImage>()
    private let lock = NSLock()
    private var waiting: [[Job]] = [[], [], []]     // tiles, large, tiles of videos
    private var working = [0, 0, 0]
    private let most = [6, 2, 2]

    init(folder: URL, reader: ImageReading, room: Int = Thumbs.rooms[2]) {
        self.folder = folder
        self.reader = reader
        self.room = room
        small.totalCostLimit = 400 << 20
        big.countLimit = 6
        big.totalCostLimit = 900 << 20
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 20) { [weak self] in self?.tidy() }
    }

    /// The most the small pictures may take on the disk, as the user can choose it. One of 640 px takes about 100 kB. The smallest
    /// still holds many screens of them; with less, scrolling back and forth would read the pictures again and again.
    static let rooms = [500, 1000, 2000, 5000, 10_000, 20_000].map { $0 * 1_000_000 }
    static func allowed(_ megabytes: Int) -> Int { rooms.last { $0 <= megabytes * 1_000_000 } ?? rooms[0] }
    private var room: Int, held: Int?, full = false      // held: what they take now, nil until it was counted
    private let sweep = NSLock()        // one at a time deletes: two in the same folder would leave something behind
    /// The smallest that takes every picture of a library ahead of time: 102 kB for one, and some room is left for other sizes.
    static func advised(_ pictures: Int) -> Int { rooms.first { $0 / 10 * 8 >= pictures * 102_000 } ?? rooms.last! }
    /// Less room: what is too much goes at once.
    func setRoom(_ bytes: Int) { stopPreparing(); lock.withLock { room = bytes }; tidy() }
    private func wrote(_ bytes: Int) {
        let now = lock.withLock { held = held.map { $0 + bytes }; if (held ?? 0) <= room || full { return false }; full = true; return true }
        if now { DispatchQueue.global(qos: .utility).async { [weak self] in self?.tidy() } }
    }

    // MARK: Ahead of time

    /// The size that tiles need most often. A smaller one is made from it, a larger one shows it until it is ready.
    static let usual = 640
    private var ahead = 0, done = 0, total = 0, closed = false, failed: Set<String> = [], era = 0
    /// How many pictures have a small one, of all. The folders are read again every few minutes, and that must not begin from nothing. Nil when there is nothing to do.
    var progress: (done: Int, of: Int)? { lock.withLock { done < total ? (done, total) : nil } }
#if TESTING
    nonisolated(unsafe) static var early = false        // the tests of the window count what is on the disk
    func pretend(_ n: Int, _ of: Int) { lock.withLock { ahead += 1; done = n; total = of } }
    func forget(_ p: Picture) { try? FileManager.default.removeItem(at: file(key(p, Self.usual))) }
    func has(_ p: Picture, _ pixels: Int) -> Bool { FileManager.default.fileExists(atPath: file(key(p, pixels)).path) }
#endif
    /// Makes the small pictures before they are needed, the newest first. Reading over a network is slow, so nobody should wait
    /// for it while looking at pictures. It gives way to everything that is on the screen. A new call takes the place of the last.
    func prepare(_ pictures: [Picture]) {
        let mine: Int? = lock.withLock { if closed { return nil }; ahead += 1; return ahead }
        guard let mine else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default, bad = self.lock.withLock { self.failed }
            // Videos come last, they take the longest.
            let all = pictures.filter { $0.id > 0 && $0.readable && !$0.missing && !$0.shut }.sorted { ($0.video ? 1 : 0, -$0.taken) < ($1.video ? 1 : 0, -$1.taken) }
                .map { Job(ticket: Ticket(), key: self.key($0, Self.usual), path: $0.path, edited: $0.edited != 0, pixels: Self.usual, large: false, done: { _ in }, date: Date(timeIntervalSince1970: Double($0.taken) / 1000)) }
                .filter { !bad.contains($0.key) }
            let jobs = all.filter { !fm.fileExists(atPath: self.file($0.key).path) }
            guard self.lock.withLock({ if self.ahead == mine { self.done = all.count - jobs.count; self.total = all.count }; return self.ahead == mine }), !jobs.isEmpty else { return }
            // Beyond this the oldest would be thrown away again to make room.
            let start = self.bytes, most = self.lock.withLock { self.room } / 10 * 8
            nonisolated(unsafe) var next = 0, sum = start
            // Measured on a server over the network: four at once are twice as fast as two, more are no faster.
            DispatchQueue.concurrentPerform(iterations: 4) { _ in
                while true {
                    while self.busy, self.lock.withLock({ self.ahead == mine }) { usleep(200_000) }
                    let n: Int? = self.lock.withLock { if self.ahead != mine || next >= jobs.count || sum > most { return nil }; next += 1; return next - 1 }
                    guard let n else { return }
                    autoreleasepool {
                        let image = self.make(jobs[n]), there = FileManager.default.fileExists(atPath: jobs[n].path), size = Leftovers.bytes([self.file(jobs[n].key)])
                        self.lock.withLock { sum += size; if image == nil, there { self.failed.insert(jobs[n].key) }; if self.ahead == mine { self.done += 1 } }
                    }
                }
            }
            self.lock.withLock { if self.ahead == mine { self.done = 0; self.total = 0 } }
        }
    }
    func stopPreparing() { lock.withLock { ahead += 1; done = 0; total = 0 } }
    private var busy: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled || lock.withLock { working != [0, 0, 0] } }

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
        let job = Job(ticket: Ticket(), key: key(p, pixels), path: p.path, edited: p.edited != 0, pixels: pixels, large: large, done: done), lane = large ? 1 : p.video ? 2 : 0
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
                // A smaller one from the disk is there at once.
                if !job.large, job.pixels > Self.usual, !FileManager.default.fileExists(atPath: file(job.key).path), let first = kept(other(job, Self.usual)) {
                    DispatchQueue.main.async { if !job.ticket.cancelled { job.done(first) } }
                }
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
        if let i = kept(job.key) { return i }
        let file = file(job.key), now = lock.withLock { era }
        guard let image = (job.pixels < Self.usual ? kept(other(job, Self.usual), pixels: job.pixels) : nil) ?? picture(job) else { return nil }
        let clear = Self.hasClearPixels(image), out = NSMutableData()
        if let d = CGImageDestinationCreateWithData(out, (clear ? "public.png" : "public.jpeg") as CFString, 1, nil) {
            CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            if CGImageDestinationFinalize(d) {
                disk.withLock {
                    guard lock.withLock({ era == now }) else { return }     // they were all deleted meanwhile
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard (try? (out as Data).write(to: file, options: .atomic)) != nil else { return }
                    // The oldest go first when the room is full. One that nobody has seen yet is as old as its picture.
                    if let d = job.date { try? FileManager.default.setAttributes([.modificationDate: min(d, Date())], ofItemAtPath: file.path) }
                    wrote(out.length)
                }
            }
        }
        return image
    }

    private let disk = NSLock()
    private func other(_ job: Job, _ pixels: Int) -> String { "\(pixels)" + job.key.dropFirst("\(job.pixels)".count) }
    /// Only files this app wrote itself, so they are read here and not in the service.
    private func kept(_ key: String, pixels: Int? = nil) -> CGImage? {
        var url = file(key)
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        if let d = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d.timeIntervalSinceNow < -86_400 {
            var v = URLResourceValues(); v.contentModificationDate = Date(); try? url.setResourceValues(v)      // it was used today
        }
        guard let pixels else { return CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private static func hasClearPixels(_ i: CGImage) -> Bool {
        guard let d = i.dataProvider?.data, let p = CFDataGetBytePtr(d) else { return false }
        for y in 0..<i.height {
            let row = p + y * i.bytesPerRow
            for x in 0..<i.width where row[x * 4 + 3] != 255 { return true }
        }
        return false
    }

    /// Only the folders with small pictures: the system keeps files of its own beside them.
    private var shelves: [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.count == 2 && $0.allSatisfy { "0123456789abcdef".contains($0) } }.map { folder.appendingPathComponent($0) }
    }
    var bytes: Int { Leftovers.bytes(shelves) }
    /// Who deletes them wants the room, so until the next start only those that are looked at are made again.
    func clear() {
        lock.withLock { closed = true; era += 1 }
        stopPreparing()
        small.removeAllObjects(); big.removeAllObjects()
        sweep.withLock {
            disk.withLock { for s in shelves { try? FileManager.default.removeItem(at: s) } }
            lock.withLock { held = 0 }
        }
    }

    /// Counts them and removes those not used for the longest time when they take too much.
    private func tidy() {
        sweep.withLock {
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey], limit = lock.withLock { room }
            var files: [(URL, Int, Date)] = [], sum = 0
            for s in shelves {
                for u in (try? FileManager.default.contentsOfDirectory(at: s, includingPropertiesForKeys: Array(keys))) ?? [] {
                    guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
                    files.append((u, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast))
                    sum += v.fileSize ?? 0
                }
            }
            if sum > limit {
                files.sort { $0.2 > $1.2 }
                while sum > limit / 10 * 9, let f = files.popLast() { if (try? FileManager.default.removeItem(at: f.0)) != nil { sum -= f.1 } }
            }
            lock.withLock { held = sum; full = false }
        }
    }
}
