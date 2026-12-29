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

    init(lanes: Int = 6) {
        idle = (0..<lanes).map { _ in Lane() }
        idleLarge = (0..<2).map { _ in Lane() }
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: T?
        var value: T? { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
    }

    private func take(_ large: Bool) -> Lane {
        state.lock(); defer { state.unlock() }
        while true {
            if let l = large ? idleLarge.popLast() : idle.popLast() { return l }
            state.wait()
        }
    }
    private func give(_ lane: Lane, _ large: Bool) {
        state.lock()
        if large { idleLarge.append(lane) } else { idle.append(lane) }
        state.broadcast()
        state.unlock()
    }

    private let alone = NSLock()
    private func call<T>(large: Bool = false, _ body: (DecoderProtocol, @escaping (T?) -> Void) -> Void) -> T? {
        var failed = false
        return call(large: large, failed: &failed, body)
    }
    private func call<T>(large: Bool = false, failed broke: inout Bool, _ body: (DecoderProtocol, @escaping (T?) -> Void) -> Void) -> T? {
        let lane = take(large)
        defer { give(lane, large) }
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
            let late = done.wait(timeout: .now() + (lane.warm ? 20 : 60)) == .timedOut
            if !late && failed.value != true { lane.warm = true; return result.value }
            c.invalidate()
            lane.connection = nil
            if late { broke = true; return nil }
        }
        broke = true
        return nil
    }

    /// Only a regular file of a sane size: opening a pipe or a device could block.
    private static func open(_ path: String) -> FileHandle? {
        let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= 2 << 30 else { Darwin.close(fd); return nil }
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
            data = call(large: true, failed: &broke) { p, done in p.imageInfo(of: file) { done($0) } }
            if broke { throw NotAsked() }
        }
        guard let data, data.count < 1 << 20 else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    func image(_ path: String, pixels: Int, large: Bool) -> CGImage? {
        guard let file = Self.open(path) else { return nil }
        let surface: IOSurface? = call(large: large) { p, done in p.decodeImage(of: file, maxPixels: pixels) { done($0) } }
        return surface.flatMap(Self.wrap)
    }

    func sandboxed(_ probe: String) -> Bool { call { p, done in p.sandboxed(probe) { done($0) } } ?? false }

    /// Wraps the surface without a copy. Refuses anything but the agreed format and sane sizes.
    private static func wrap(_ s: IOSurface) -> CGImage? {
        let w = s.width, h = s.height
        guard w > 0, h > 0, w <= 16384, h <= 16384, s.pixelFormat == 0x42475241, s.bytesPerElement == 4, s.bytesPerRow >= w * 4,
              s.allocationSize >= s.bytesPerRow * h, s.lock(options: .readOnly, seed: nil) == 0 else { return nil }
        let held = Unmanaged.passRetained(s)
        guard let provider = CGDataProvider(dataInfo: held.toOpaque(), data: s.baseAddress, size: s.bytesPerRow * h, releaseData: { info, _, _ in
            let surface = Unmanaged<IOSurface>.fromOpaque(info!).takeRetainedValue()
            surface.unlock(options: .readOnly, seed: nil)
        }) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s.bytesPerRow, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
