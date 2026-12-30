import CoreGraphics
import Foundation
import ImageIO
import IOSurface

/// Who reads picture files. The app uses the sandboxed service (App/DecoderClient.swift), the tests
/// of the core call the same decoding code directly.
protocol ImageReading: Sendable {
    /// ImageIO's properties of the first picture. nil: not a picture. Throws when it could not be asked, which says nothing about the file. Blocks its thread.
    func properties(_ path: String) throws -> [String: Any]?
    /// The same of a video: width, height, length, local, made, make and model, see FilmDecoding.info.
    func film(_ path: String) throws -> [String: Any]?
    /// Upright, at most `pixels` on the long side. Of a video one frame. Blocks its thread.
    func image(_ path: String, pixels: Int, large: Bool) -> CGImage?
    /// The same for editing and saving: 16 bits for each colour when `deep`.
    func original(_ path: String, pixels: Int, deep: Bool) -> CGImage?
    /// Writes the picture with another orientation mark into the empty file `to`. The picture data are copied as they are.
    func turn(_ path: String, orientation: Int, to: String) -> Bool
    /// Encodes `pixels` into the empty file `to`, with the details of the picture at `path`.
    func write(_ pixels: IOSurface, _ encoding: Encoding, details path: String, to: String) -> Bool
    /// Goes through all data of a picture or a video. `kind`: the ending of its name in small letters. Blocks its thread, for a long video for minutes.
    func check(_ path: String, kind: String) -> Health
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
    static let videos: Set<String> = ["mov", "mp4", "m4v", "3gp", "mts", "m2ts", "avi", "mpg", "mpeg"]
    /// All that the library shows. Drawings and icons only when they are asked for: a folder with a program in it holds hundreds.
    static func kinds(drawings: Bool) -> Set<String> { drawings ? suffixes.union(Self.drawings) : suffixes }
    static let suffixes = pictures.union(videos)
    static let drawings: Set<String> = ["svg", "ico", "icns"]
    static let raw: Set<String> = ["dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "sr2", "srf", "raf", "orf", "rw2", "rwl", "pef", "srw", "3fr", "fff", "iiq", "dcr", "erf", "mrw"]
    static let pictures: Set<String> = raw.union(["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif", "hif", "heics", "avif", "webp", "tif", "tiff", "gif", "bmp", "jxl",
                                                  "psd", "jp2", "j2k", "jpf", "jpx", "tga", "exr", "hdr"])

    static func read(_ picture: Picture, with reader: ImageReading) -> Picture {
        var p = picture
        p.width = 0; p.height = 0; p.camera = ""
        p.takenFromFile = true
        p.taken = Grouping.wallClock(p.modified)
        p.shut = false
        p.length = 0
        if p.video { return film(p, with: reader) }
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
        p.camera = camera(tiff[kCGImagePropertyTIFFMake as String], tiff[kCGImagePropertyTIFFModel as String])
        return p
    }
    private static func camera(_ make: Any?, _ model: Any?) -> String {
        let make = (make as? String ?? "").trimmingCharacters(in: .whitespaces), model = (model as? String ?? "").trimmingCharacters(in: .whitespaces)
        return make.isEmpty || model.lowercased().hasPrefix(make.lowercased()) ? model : "\(make) \(model)".trimmingCharacters(in: .whitespaces)
    }
    private static func film(_ picture: Picture, with reader: ImageReading) -> Picture {
        var p = picture
        let found: [String: Any]?
        do { found = try reader.film(p.path) } catch { p.shut = true; return p }
        guard let all = found else { return p }
        func number(_ k: String) -> Int { (all[k] as? NSNumber)?.intValue ?? 0 }
        p.width = max(0, number("width")); p.height = max(0, number("height")); p.length = max(0, number("length"))
        p.camera = camera(all["make"], all["model"])
        // Phones of Apple write the time of the place. The other field should be UTC, but many cameras write the time of the
        // place there too. The file is written when the recording ends, so its own time tells which of the two it is.
        if let t = (all["local"] as? String).flatMap(Grouping.exif) { p.taken = t; p.takenFromFile = false } else {
            let made = number("made")
            if made > 631_152_000_000 {     // 1990: a clock that was never set gives 1904 or 1970
                let real = Grouping.wallClock(made), file = Grouping.wallClock(p.modified), near = p.length + 120_000
                p.taken = abs(file - made) <= near && abs(file - real) > near ? made : real
                p.takenFromFile = false
            }
        }
        return p
    }
}
