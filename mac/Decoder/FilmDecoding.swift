import AVFoundation
import CoreGraphics
import Foundation
import IOSurface

/// What the library has to know of a video, and one frame of it. Playing is the work of the app.
enum FilmDecoding {
    /// By the descriptor: the service has no path. A copy of it, so that nothing depends on who reads the file beside it.
    static func asset(_ file: FileHandle, kind: String, precise: Bool = false) -> AVURLAsset {
        let types = ["mov": "video/quicktime", "mp4": "video/mp4", "m4v": "video/x-m4v", "3gp": "video/3gpp", "avi": "video/avi", "mts": "video/mp2t", "m2ts": "video/mp2t", "mpg": "video/mpeg", "mpeg": "video/mpeg"]
        return AVURLAsset(url: URL(fileURLWithPath: "/dev/fd/\(file.fileDescriptor)"), options: [AVURLAssetOverrideMIMETypeKey: types[kind] ?? "video/mp4", AVURLAssetPreferPreciseDurationAndTimingKey: precise])
    }

    private final class Answer<T>: @unchecked Sendable { var value: T? }

    /// Waits for the system on this thread. Swift offers only tasks for it, and many threads that wait for tasks
    /// could take all those that tasks run on, so the call of Objective-C is used.
    private static func load(_ o: NSObject, _ keys: [String]) {
        let done = DispatchSemaphore(value: 0), told: @convention(block) () -> Void = { done.signal() }
        o.perform(NSSelectorFromString("loadValuesAsynchronouslyForKeys:completionHandler:"), with: keys as NSArray, with: told)
        done.wait()
    }
    private static func value<R: AVAsynchronousKeyValueLoading, T>(_ o: R, _ p: AVAsyncProperty<R, T>) -> T? { if case .loaded(let v) = o.status(of: p) { v } else { nil } }

    /// A property list: width and height as seen, length in ms, "local" = the date as text of the place, "made" = the date in ms, make, model, place = where, as ISO 6709.
    /// Without a width when the system cannot decode it. nil: not a video.
    static func info(_ file: FileHandle, kind: String) -> Data? {
        let a = asset(file, kind: kind)
        load(a, ["tracks", "duration", "metadata", "creationDate"])
        guard let tracks = value(a, .tracks), !tracks.isEmpty else { return nil }
        var out: [String: Any] = [:]
        if let d = value(a, .duration), d.isNumeric, d.seconds.isFinite, d.seconds > 0 { out["length"] = Int(min(d.seconds, 1e7) * 1000) }
        if let t = tracks.first(where: { $0.mediaType == .video }) {
            load(t, ["naturalSize", "preferredTransform", "decodable"])
            if value(t, .isDecodable) == true, let size = value(t, .naturalSize), let turn = value(t, .preferredTransform) {
                let r = CGRect(origin: .zero, size: size).applying(turn)
                if r.width.isFinite, r.height.isFinite, r.width >= 1, r.height >= 1, r.width <= 16384, r.height <= 16384 { out["width"] = Int(r.width.rounded()); out["height"] = Int(r.height.rounded()) }
            }
        }
        let notes = value(a, .metadata) ?? []
        func note(_ ids: [AVMetadataIdentifier]) -> AVMetadataItem? {
            for id in ids { if let i = AVMetadataItem.metadataItems(from: notes, filteredByIdentifier: id).first { load(i, ["value"]); return i } }
            return nil
        }
        func text(_ ids: AVMetadataIdentifier...) -> String? { note(ids).flatMap { value($0, .stringValue) ?? nil } }
        if let t = text(.quickTimeMetadataCreationDate) { out["local"] = String(t.prefix(40)) }
        if let i = value(a, .creationDate) ?? nil {
            load(i, ["value"])
            if let d = value(i, .dateValue) ?? nil, d.timeIntervalSince1970.isFinite, abs(d.timeIntervalSince1970) < 1e11 { out["made"] = Int(d.timeIntervalSince1970 * 1000) }
        }
        if let t = text(.commonIdentifierMake, .quickTimeMetadataMake) { out["make"] = String(t.prefix(200)) }
        if let t = text(.commonIdentifierModel, .quickTimeMetadataModel) { out["model"] = String(t.prefix(200)) }
        if let t = text(.quickTimeMetadataLocationISO6709, .commonIdentifierLocation, .quickTimeUserDataLocationISO6709) { out["place"] = String(t.prefix(60)) }
        return try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)
    }

    /// The frame at one second, in a shorter one that of its middle: the first is often black.
    static func frame(_ file: FileHandle, kind: String, maxPixels: Int) -> IOSurface? {
        let a = asset(file, kind: kind), cap = CGFloat(min(maxPixels, 8192))
        load(a, ["duration"])
        let length = value(a, .duration).map { $0.isNumeric && $0.seconds.isFinite ? $0.seconds : 0 } ?? 0
        let g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: cap, height: cap)
        g.requestedTimeToleranceBefore = .positiveInfinity
        g.requestedTimeToleranceAfter = .positiveInfinity
        let done = DispatchSemaphore(value: 0), answer = Answer<CGImage>()
        g.generateCGImageAsynchronously(for: CMTime(seconds: max(0, min(1, length / 2)), preferredTimescale: 600)) { i, _, _ in answer.value = i; done.signal() }
        done.wait()
        guard let i = answer.value, i.width > 0, i.height > 0, i.width <= 16384, i.height <= 16384,
              let s = IOSurface(properties: [.width: i.width, .height: i.height, .bytesPerElement: 4, .pixelFormat: 0x42475241]) else { return nil }
        s.lock(options: [], seed: nil)
        defer { s.unlock(options: [], seed: nil) }
        guard let c = CGContext(data: s.baseAddress, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        c.setFillColor(.black); c.fill(CGRect(x: 0, y: 0, width: i.width, height: i.height))
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return s
    }
}
