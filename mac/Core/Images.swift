import CoreGraphics
import Foundation
import ImageIO

/// Who reads picture files. The app uses the sandboxed service (App/DecoderClient.swift), the tests
/// of the core call the same decoding code directly.
protocol ImageReading: Sendable {
    /// ImageIO's properties of the first picture. nil: not a picture. Blocks its thread.
    func properties(_ path: String) -> [String: Any]?
    /// Upright, at most `pixels` on the long side. Blocks its thread.
    func image(_ path: String, pixels: Int, large: Bool) -> CGImage?
}

enum Metadata {
    static let suffixes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "avif", "webp", "tif", "tiff", "gif", "bmp", "jxl",
                                        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"]

    static func read(_ picture: Picture, with reader: ImageReading) -> Picture {
        var p = picture
        p.width = 0; p.height = 0; p.camera = ""
        p.takenFromFile = true
        p.taken = Grouping.wallClock(p.modified)
        guard let all = reader.properties(p.path) else { return p }
        func number(_ key: CFString) -> Int { (all[key as String] as? NSNumber)?.intValue ?? 0 }
        let turned = number(kCGImagePropertyOrientation) >= 5
        let w = number(kCGImagePropertyPixelWidth), h = number(kCGImagePropertyPixelHeight)
        if w > 0 && h > 0 { p.width = turned ? h : w; p.height = turned ? w : h }
        let exif = all[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = all[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        for text in [exif[kCGImagePropertyExifDateTimeOriginal as String], exif[kCGImagePropertyExifDateTimeDigitized as String], tiff[kCGImagePropertyTIFFDateTime as String]] {
            guard let text = text as? String, let t = Grouping.exif(text) else { continue }
            p.taken = t
            p.takenFromFile = false
            break
        }
        func text(_ key: CFString) -> String { (tiff[key as String] as? String ?? "").trimmingCharacters(in: .whitespaces) }
        let make = text(kCGImagePropertyTIFFMake), model = text(kCGImagePropertyTIFFModel)
        p.camera = make.isEmpty || model.lowercased().hasPrefix(make.lowercased()) ? model : "\(make) \(model)".trimmingCharacters(in: .whitespaces)
        return p
    }
}
