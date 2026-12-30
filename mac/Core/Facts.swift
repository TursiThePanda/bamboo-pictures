import Foundation
import ImageIO

/// What the file itself tells of a picture beyond its row in the library. Read when the details are open, and not kept.
struct Facts: Sendable, Equatable {
    var exposure = ""           // "f/2.8 · 1/250 s · ISO 200 · 35 mm"
    var lens = ""
    var correction = ""         // "+0.7 EV"; empty when there was none
    var flash = false
    var colours = ""            // "Display P3 · 10 bit"; empty for the usual sRGB with 8
    var place: (latitude: Double, longitude: Double)?
    var done: [Change] = []     // what the edits changed
    enum Change: Sendable { case look, crop, turn, cover }

    static func == (a: Facts, b: Facts) -> Bool {
        a.exposure == b.exposure && a.lens == b.lens && a.correction == b.correction && a.flash == b.flash && a.colours == b.colours && a.done == b.done && a.place?.latitude == b.place?.latitude && a.place?.longitude == b.place?.longitude
    }
    var empty: Bool { self == Facts() }

    /// `all` is what ImageReading.properties gives.
    init(_ all: [String: Any] = [:], edits: Edits? = nil) {
        func part(_ k: CFString) -> [String: Any] { all[k as String] as? [String: Any] ?? [:] }
        func number(_ v: Any?) -> Double? { ((v as? NSNumber) ?? (v as? [NSNumber])?.first).flatMap { $0.doubleValue.isFinite ? $0.doubleValue : nil } }
        let exif = part(kCGImagePropertyExifDictionary), aux = part(kCGImagePropertyExifAuxDictionary), gps = part(kCGImagePropertyGPSDictionary)
        var line: [String] = []
        if let f = number(exif[kCGImagePropertyExifFNumber as String]), f > 0, f < 1000 { line.append("f/" + Self.short(f)) }
        if let t = number(exif[kCGImagePropertyExifExposureTime as String]), t > 0, t < 1e6 { line.append(Self.time(t)) }
        if let i = number(exif[kCGImagePropertyExifISOSpeedRatings as String]), i > 0, i < 1e8 { line.append("ISO \(Int(i))") }
        if let l = number(exif[kCGImagePropertyExifFocalLength as String]), l > 0, l < 1e5 { line.append(Self.short(l) + " mm") }
        exposure = line.joined(separator: " · ")
        lens = [exif[kCGImagePropertyExifLensModel as String], aux[kCGImagePropertyExifAuxLensModel as String]].lazy.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) }.first { !$0.isEmpty && $0 != "----" } ?? ""
        if let v = number(exif[kCGImagePropertyExifExposureBiasValue as String]), abs(v) >= 0.05, abs(v) < 20 { correction = (v > 0 ? "+" : "−") + Self.short(abs(v)) + " EV" }
        if let v = number(exif[kCGImagePropertyExifFlash as String]), v >= 0, v < 65536 { flash = Int(v) & 1 == 1 }
        let profile = (all[kCGImagePropertyProfileName as String] as? String ?? "").trimmingCharacters(in: .whitespaces), bits = Int(min(64, max(0, number(all[kCGImagePropertyDepth as String]) ?? 0)))
        if !profile.isEmpty && !profile.hasPrefix("sRGB") || bits > 8 { colours = [profile, bits > 0 ? tr("%1 bit", String(bits)) : ""].filter { !$0.isEmpty }.joined(separator: " · ") }
        if let a = number(gps[kCGImagePropertyGPSLatitude as String]), let b = number(gps[kCGImagePropertyGPSLongitude as String]), abs(a) <= 90, abs(b) <= 180, a != 0 || b != 0 {    // 0, 0 is a camera that did not know
            place = ((gps[kCGImagePropertyGPSLatitudeRef as String] as? String)?.uppercased() == "S" ? -abs(a) : a, (gps[kCGImagePropertyGPSLongitudeRef as String] as? String)?.uppercased() == "W" ? -abs(b) : b)
        }
        if let e = edits {
            if !e.look.isPlain { done.append(.look) }
            if e.crop != .whole || e.angle != 0 { done.append(.crop) }
            if e.turns != 0 || e.mirrored { done.append(.turn) }
            if !e.covers.isEmpty { done.append(.cover) }
        }
    }
    static func read(_ p: Picture, with reader: ImageReading) -> Facts { (try? asked(p, with: reader)) ?? Facts() }
    /// Throws when the file could not be asked.
    static func asked(_ p: Picture, with reader: ImageReading) throws -> Facts {
        guard p.video else { return Facts(try reader.properties(p.path) ?? [:], edits: p.edited != 0 ? (try? Edits.read(p.path)) ?? nil : nil) }
        var f = Facts()
        f.place = (try reader.film(p.path)?["place"] as? String).flatMap(Spot.iso).map { ($0.0, $0.1) }
        return f
    }
    private static func short(_ v: Double) -> String { let s = String(format: "%.1f", v); return s.hasSuffix(".0") ? String(s.dropLast(2)) : s }
    /// As cameras show it: "1/250 s", "0.5 s", "30 s".
    static func time(_ t: Double) -> String { t < 0.29 ? "1/\(Int((1 / max(1e-6, t)).rounded())) s" : short(t) + " s" }
    /// "50.0755° N, 14.4378° E"
    var placeText: String { place.map { String(format: "%.4f° %@, %.4f° %@", abs($0.latitude), $0.latitude < 0 ? "S" : "N", abs($0.longitude), $0.longitude < 0 ? "W" : "E") } ?? "" }
}
