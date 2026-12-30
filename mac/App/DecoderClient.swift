import CoreGraphics
import Foundation
import IOSurface

/// The app's side of the sandboxed decoder. A crash or a hang there gives nil and never takes the app with it.
/// Requests on one connection run one after another, so there are several connections to the one service.
final class DecoderClient: ImageReading, @unchecked Sendable {
    private final class Lane: @unchecked Sendable { var connection: NSXPCConnection?; var warm = false }
    private let state = NSCondition()
    private var idle: [Lane]
    /// Lanes of the picture the user opened: they never wait for tiles.
    private var idleLarge: [Lane]
    /// For saving, which takes long and must hold up neither tiles nor the open picture.
    private var idleSlow: [Lane]
    /// Videos can take long to open, and pictures must not wait for them.
    private var idleFilms: [Lane]
    private enum Kind { case tiles, large, slow, films }

    /// Six for the tiles on the screen and four for what is made ahead, so that neither waits for the other.
    init(lanes: Int = 10) {
        idle = (0..<lanes).map { _ in Lane() }
        idleLarge = (0..<2).map { _ in Lane() }
        idleSlow = (0..<3).map { _ in Lane() }
        idleFilms = (0..<2).map { _ in Lane() }
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: T?
        var value: T? { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
    }

    private func take(_ kind: Kind) -> Lane {
        state.lock(); defer { state.unlock() }
        while true {
            if let l = kind == .slow ? idleSlow.popLast() : kind == .large ? idleLarge.popLast() : kind == .films ? idleFilms.popLast() : idle.popLast() { return l }
            state.wait()
        }
    }
    private func give(_ lane: Lane, _ kind: Kind) {
        state.lock()
        switch kind { case .slow: idleSlow.append(lane); case .large: idleLarge.append(lane); case .films: idleFilms.append(lane); case .tiles: idle.append(lane) }
        state.broadcast()
        state.unlock()
    }

    private let alone = NSLock()
    private func call<T>(_ kind: Kind = .tiles, _ body: (DecoderProtocol, @escaping (T?) -> Void) -> Void) -> T? {
        var failed = false
        return call(kind, failed: &failed, body)
    }
    private func call<T>(_ kind: Kind = .tiles, limit: Double = 300, failed broke: inout Bool, _ body: (DecoderProtocol, @escaping (T?) -> Void) -> Void) -> T? {
        let lane = take(kind)
        defer { give(lane, kind) }
        // A crash of the service also ends requests that did nothing wrong, so a failed one is tried once more.
        for _ in 0..<2 {
            let c: NSXPCConnection
            if let old = lane.connection { c = old } else {
                c = NSXPCConnection(serviceName: (Bundle.main.bundleIdentifier ?? "") + ".decoder")
                c.remoteObjectInterface = NSXPCInterface(with: DecoderProtocol.self)
                c.resume()
                lane.connection = c
                lane.warm = false
            }
            let done = DispatchSemaphore(value: 0), result = Box<T>(), failed = Box<Bool>()
            let proxy = c.remoteObjectProxyWithErrorHandler { _ in failed.value = true; done.signal() } as! DecoderProtocol
            body(proxy) { result.value = $0; done.signal() }
            // The first answer after an install can take long: the system checks the signature first.
            let late = done.wait(timeout: .now() + (kind == .slow ? limit : lane.warm && kind != .films ? 20 : 60)) == .timedOut
            if !late && failed.value != true { lane.warm = true; return result.value }
            c.invalidate()
            lane.connection = nil
            if late { broke = true; return nil }
        }
        broke = true
        return nil
    }

    /// Only a regular file of a sane size: opening a pipe or a device could block.
    private static func open(_ path: String, most: Int = 2 << 30) -> FileHandle? {
        let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= most else { Darwin.close(fd); return nil }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func properties(_ path: String) throws -> [String: Any]? {
        guard let file = Self.open(path) else {
            var st = stat()
            if stat(path, &st) == 0, st.st_size == 0 || st.st_size > 2 << 30 { return nil }
            throw NotAsked()
        }
        // A picture that breaks the decoder also ends the requests beside it. Alone in a second try it can only blame itself.
        var broke = false
        var data: Data? = call(failed: &broke) { p, done in p.imageInfo(of: file) { done($0) } }
        if broke {
            alone.lock(); defer { alone.unlock() }
            broke = false
            data = call(.large, failed: &broke) { p, done in p.imageInfo(of: file) { done($0) } }
            if broke { throw NotAsked() }
        }
        guard let data, data.count < 1 << 20 else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    private static func ending(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }
    func film(_ path: String) throws -> [String: Any]? {
        guard let file = Self.open(path, most: .max) else {
            var st = stat()
            if stat(path, &st) == 0, st.st_size == 0 { return nil }
            throw NotAsked()
        }
        var broke = false
        let data: Data? = call(.films, failed: &broke) { p, done in p.filmInfo(of: file, kind: Self.ending(path)) { done($0) } }
        if broke { throw NotAsked() }
        guard let data, data.count < 1 << 20 else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    func image(_ path: String, pixels: Int, large: Bool) -> CGImage? {
        if Metadata.videos.contains(Self.ending(path)) {
            guard let file = Self.open(path, most: .max) else { return nil }
            let surface: IOSurface? = call(.films) { p, done in p.filmFrame(of: file, kind: Self.ending(path), maxPixels: pixels) { done($0) } }
            return surface.flatMap(Self.wrap)
        }
        guard let file = Self.open(path) else { return nil }
        let surface: IOSurface? = call(large ? .large : .tiles) { p, done in p.decodeImage(of: file, maxPixels: pixels) { done($0) } }
        return surface.flatMap(Self.wrap)
    }

    func original(_ path: String, pixels: Int, deep: Bool) -> CGImage? {
        guard let file = Self.open(path) else { return nil }
        let surface: IOSurface? = call(deep ? .slow : .large) { p, done in
            if deep { p.decodeDeep(of: file, maxPixels: pixels) { done($0) } } else { p.decodeImage(of: file, maxPixels: pixels) { done($0) } }
        }
        return surface.flatMap(Self.wrap)
    }
    func turn(_ path: String, orientation: Int, to: String) -> Bool {
        guard let file = Self.open(path), let out = FileHandle(forWritingAtPath: to) else { return false }
        return call(.slow) { p, done in p.turnImage(of: file, to: out, orientation: orientation) { done($0) } } ?? false
    }
    func write(_ pixels: IOSurface, _ e: Encoding, details path: String, to: String) -> Bool {
        guard let file = Self.open(path), let out = FileHandle(forWritingAtPath: to) else { return false }
        return call(.slow) { p, done in p.writeImage(pixels, detailsOf: file, to: out, how: e.how) { done($0) } } ?? false
    }

    /// No answer is no verdict: a file that the service cannot finish is not called damaged.
    func check(_ path: String, kind: String) -> Health {
        let video = Import.videos.contains(kind)
        guard let file = Self.open(path, most: video ? .max : 2 << 30) else { return .unknown }
        var st = stat(), broke = false
        fstat(file.fileDescriptor, &st)
        let limit = 300 + Double(st.st_size) / 4e6      // long videos on a slow disk
        let said: String? = call(.slow, limit: limit + 10, failed: &broke) { p, done in p.checkFile(file, kind: kind, limit: limit) { done($0) } }
        return broke ? .unknown : said.flatMap(Health.init) ?? .unknown
    }

    func sandboxed(_ probe: String) -> Bool { call { p, done in p.sandboxed(probe) { done($0) } } ?? false }

    /// Wraps the surface without a copy. Refuses anything but the agreed format and sane sizes.
    private static func wrap(_ s: IOSurface) -> CGImage? {
        let w = s.width, h = s.height
        guard w > 0, h > 0, w <= 16384, h <= 16384, s.pixelFormat == 0x42475241 && s.bytesPerElement == 4 || s.pixelFormat == 0x52476841 && s.bytesPerElement == 8, s.bytesPerRow >= w * s.bytesPerElement,
              s.allocationSize >= s.bytesPerRow * h, s.lock(options: .readOnly, seed: nil) == 0 else { return nil }
        let held = Unmanaged.passRetained(s)
        guard let provider = CGDataProvider(dataInfo: held.toOpaque(), data: s.baseAddress, size: s.bytesPerRow * h, releaseData: { info, _, _ in
            let surface = Unmanaged<IOSurface>.fromOpaque(info!).takeRetainedValue()
            surface.unlock(options: .readOnly, seed: nil)
        }) else { return nil }
        let deep = s.bytesPerElement == 8
        let info = deep ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue : CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(width: w, height: h, bitsPerComponent: deep ? 16 : 8, bitsPerPixel: deep ? 64 : 32, bytesPerRow: s.bytesPerRow, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
