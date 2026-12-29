import CoreGraphics
import Foundation
import ImageIO
import IOSurface

/// Who reads picture files. The app uses the sandboxed service (App/DecoderClient.swift), the tests
/// of the core call the same decoding code directly.
protocol ImageReading: Sendable {
    /// ImageIO's properties of the first picture. nil: not a picture. Throws when it could not be asked, which says nothing about the file. Blocks its thread.
    func properties(_ path: String) throws -> [String: Any]?
    /// Upright, at most `pixels` on the long side. Blocks its thread.
    func image(_ path: String, pixels: Int, large: Bool) -> CGImage?
    /// The same for editing and saving: 16 bits for each colour when `deep`.
    func original(_ path: String, pixels: Int, deep: Bool) -> CGImage?
    /// Writes the picture with another orientation mark into the empty file `to`. The picture data are copied as they are.
    func turn(_ path: String, orientation: Int, to: String) -> Bool
    /// Encodes `pixels` into the empty file `to`, with the details of the picture at `path`.
    func write(_ pixels: IOSurface, _ encoding: Encoding, details path: String, to: String) -> Bool
}

/// How a picture is saved.
struct Encoding: Codable, Sendable, Equatable {
    enum Format: String, Codable, Sendable, CaseIterable {
        case jpeg, heic, avif, png, tiff
        var title: String { rawValue.uppercased() }
        var type: String { "public." + rawValue }
        var suffix: String { self == .jpeg ? "jpg" : rawValue }
        var lossy: Bool { self != .png && self != .tiff }
        init?(kind: String) { self.init(rawValue: kind == "jpg" ? "jpeg" : kind) }
    }
    var format = Format.jpeg
    var quality = 0.85
    var details = true          // date, camera and the rest
    var place = true            // where it was taken
    var srgb = false            // otherwise Display P3
    var opaque = true
    /// For the service, see ImageDecoding.write.
    var how: [String: Any] { ["type": format.type, "quality": quality, "details": details, "place": place, "srgb": srgb, "opaque": opaque] }
}

struct NotAsked: Error {}

enum Metadata {
    static let suffixes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "avif", "webp", "tif", "tiff", "gif", "bmp", "jxl",
                                        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2"]

    static func read(_ picture: Picture, with reader: ImageReading) -> Picture {
        var p = picture
        p.width = 0; p.height = 0; p.camera = ""
        p.takenFromFile = true
        p.taken = Grouping.wallClock(p.modified)
        p.shut = false
        let found: [String: Any]?
        do { found = try reader.properties(p.path) } catch { p.shut = true; return p }
        guard let all = found else { return p }
        func number(_ key: CFString) -> Int { (all[key as String] as? NSNumber)?.intValue ?? 0 }
        let turned = number(kCGImagePropertyOrientation) >= 5
        let w = number(kCGImagePropertyPixelWidth), h = number(kCGImagePropertyPixelHeight)
        if w > 0 && h > 0 { p.width = turned ? h : w; p.height = turned ? w : h }
        if p.edited != 0, p.readable, let e = try? Edits.read(p.path) {
            let s = e.result(CGSize(width: p.width, height: p.height))
            p.width = Int(s.width); p.height = Int(s.height)
        }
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
