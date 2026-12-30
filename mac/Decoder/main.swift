import Foundation
import IOSurface

final class Decoder: NSObject, DecoderProtocol {
    func imageInfo(of file: FileHandle, reply: @escaping (Data?) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        autoreleasepool { reply(ImageDecoding.info(file)) }
    }
    func decodeImage(of file: FileHandle, maxPixels: Int, reply: @escaping (IOSurface?) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        autoreleasepool { reply(maxPixels > 0 ? ImageDecoding.decode(file, maxPixels: maxPixels, fromImageAlways: true)?.0 : nil) }
    }
    func decodeDeep(of file: FileHandle, maxPixels: Int, reply: @escaping (IOSurface?) -> Void) {
        let t = Watchdog.begin(300); defer { Watchdog.end(t) }
        autoreleasepool { reply(maxPixels > 0 ? ImageDecoding.decode(file, maxPixels: maxPixels, fromImageAlways: true, deep: true)?.0 : nil) }
    }
    func turnImage(of file: FileHandle, to output: FileHandle, orientation: Int, reply: @escaping (Bool) -> Void) {
        let t = Watchdog.begin(300); defer { Watchdog.end(t) }
        autoreleasepool { reply(ImageDecoding.turn(file, to: output, orientation: orientation)) }
    }
    func writeImage(_ pixels: IOSurface, detailsOf file: FileHandle, to output: FileHandle, how: [String: Any], reply: @escaping (Bool) -> Void) {
        let t = Watchdog.begin(300); defer { Watchdog.end(t) }
        autoreleasepool { reply(ImageDecoding.write(pixels, details: file, to: output, how: how)) }
    }
    func checkFile(_ file: FileHandle, kind: String, limit: Double, reply: @escaping (String?) -> Void) {
        let t = Watchdog.begin(limit); defer { Watchdog.end(t) }
        autoreleasepool { reply(FileCheck.check(file, kind: kind).rawValue) }
    }
    func filmInfo(of file: FileHandle, kind: String, reply: @escaping (Data?) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        autoreleasepool { reply(FilmDecoding.info(file, kind: kind)) }
    }
    func filmFrame(of file: FileHandle, kind: String, maxPixels: Int, reply: @escaping (IOSurface?) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        autoreleasepool { reply(maxPixels > 0 ? FilmDecoding.frame(file, kind: kind, maxPixels: maxPixels) : nil) }
    }
    func sandboxed(_ probe: String, reply: @escaping (Bool) -> Void) {
        let fd = open(probe, O_RDONLY)
        if fd >= 0 { close(fd) }
        reply(fd < 0)
    }
}

/// A request that never ends (a codec bug, a crafted file) holds a thread of this process, and the
/// app ending its connection does not free it. When one has run for its limit in seconds the service
/// exits, and launchd starts it clean at the next call. Callers in flight get an error and the
/// app tries them once more.
enum Watchdog {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var running: [Int: Double] = [:]
    nonisolated(unsafe) private static var serial = 0
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?

    private static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    static func begin(_ limit: Double = 90) -> Int {
        lock.lock(); defer { lock.unlock() }
        serial += 1
        running[serial] = now + limit
        return serial
    }

    static func end(_ token: Int) {
        lock.lock(); running[token] = nil; lock.unlock()
    }

    static func start() {
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now() + 5, repeating: 5)
        t.setEventHandler {
            lock.lock()
            let first = running.values.min()
            lock.unlock()
            if let first, now > first { exit(1) }
        }
        t.resume()
        timer = t
    }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: DecoderProtocol.self)
        c.exportedObject = Decoder()
        c.resume()
        return true
    }
}

Watchdog.start()
let delegate = Delegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
