import CoreGraphics
import CoreImage
import Foundation

/// A part of a picture, 0 to 1 from the top left.
struct Part: Codable, Sendable, Equatable {
    var x = 0.0, y = 0.0, w = 1.0, h = 1.0
    static let whole = Part()
    var midX: Double { x + w / 2 }
    var midY: Double { y + h / 2 }
    var sane: Bool { [x, y, w, h].allSatisfy(\.isFinite) && w > 0 && h > 0 && x >= -0.001 && y >= -0.001 && x + w <= 1.001 && y + h <= 1.001 }
}

/// What was done to a picture. The original stays as it is, this lies beside it as "<name>.bamboo" and is worked out
/// again each time. The order is fixed: covers, mirror, quarter turns, straighten, crop, light and colour.
struct Edits: Codable, Sendable, Equatable {
    struct Cover: Codable, Sendable, Equatable { var part = Part(), pixels = false }     // of the original picture as it stands upright
    /// Light and colour, what can be copied to another picture and kept as a preset. -100 to 100, sharpness from 0; exposure in stops.
    struct Look: Codable, Sendable, Equatable {
        var exposure = 0.0, highlights = 0.0, shadows = 0.0, contrast = 0.0, warmth = 0.0, tint = 0.0, saturation = 0.0, sharpness = 0.0
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            func n(_ k: CodingKeys, _ low: Double = -100, _ high: Double = 100) throws -> Double { let v = try c.decodeIfPresent(Double.self, forKey: k) ?? 0; return v.isFinite ? min(high, max(low, v)) : 0 }
            exposure = try n(.exposure, -3, 3); highlights = try n(.highlights); shadows = try n(.shadows); contrast = try n(.contrast)
            warmth = try n(.warmth); tint = try n(.tint); saturation = try n(.saturation); sharpness = try n(.sharpness, 0)
        }
    }
    static let newest = 1
    var version = newest
    var covers: [Cover] = []
    var mirrored = false
    var turns = 0           // quarters clockwise, 0 to 3
    var angle = 0.0         // degrees clockwise, -45 to 45
    var crop = Part.whole   // of the turned picture; stays where it is when the picture is straightened behind it
    var look = Look()

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        guard version >= 1 && version <= Self.newest else { throw CocoaError(.coderReadCorrupt) }
        covers = try c.decodeIfPresent([Cover].self, forKey: .covers) ?? []
        mirrored = try c.decodeIfPresent(Bool.self, forKey: .mirrored) ?? false
        turns = ((try c.decodeIfPresent(Int.self, forKey: .turns) ?? 0) % 4 + 4) % 4
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0
        crop = try c.decodeIfPresent(Part.self, forKey: .crop) ?? .whole
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? Look()
        guard angle.isFinite, abs(angle) <= 45, crop.sane, covers.count <= 1000, covers.allSatisfy(\.part.sane) else { throw CocoaError(.coderReadCorrupt) }
    }
    var nothing: Bool { self == Edits() }

    // MARK: Turning

    mutating func turn(clockwise: Bool) {
        turns = (turns + (clockwise ? 1 : 3)) % 4
        let c = crop
        crop = clockwise ? Part(x: 1 - c.y - c.h, y: c.x, w: c.h, h: c.w) : Part(x: c.y, y: 1 - c.x - c.w, w: c.h, h: c.w)
    }
    /// Left and right as it is seen now.
    mutating func mirror() {
        mirrored.toggle()
        turns = (4 - turns) % 4
        angle = -angle
        crop.x = 1 - crop.x - crop.w
    }

    // MARK: Sizes. `size` is the original picture as it stands upright.

    func turned(_ size: CGSize) -> CGSize { turns % 2 == 0 ? size : CGSize(width: size.height, height: size.width) }
    /// In whole points of the turned picture.
    private func cut(_ size: CGSize) -> CGRect {
        let t = turned(size), w = max(1, (crop.w * t.width).rounded()), h = max(1, (crop.h * t.height).rounded())
        return CGRect(x: min(max(0, (crop.x * t.width).rounded()), max(0, t.width - w)), y: min(max(0, (crop.y * t.height).rounded()), max(0, t.height - h)), width: w, height: h)
    }
    func result(_ size: CGSize) -> CGSize { cut(size).size }
    /// How large the original has to be read so that the result has `pixels` on its long side.
    func needed(_ pixels: Int, _ size: CGSize) -> Int {
        let r = result(size)
        return max(1, Int((Double(pixels) * max(size.width, size.height) / max(r.width, r.height)).rounded(.up)))
    }

    /// Whether the straightened picture fills the whole part.
    static func filled(_ c: Part, _ angle: Double, _ t: CGSize) -> Bool {
        let a = angle * .pi / 180, e = 1e-6
        for (x, y) in [(c.x, c.y), (c.x + c.w, c.y), (c.x, c.y + c.h), (c.x + c.w, c.y + c.h)] {
            let u = (x - 0.5) * t.width, v = (y - 0.5) * t.height
            if abs(u * cos(a) + v * sin(a)) > t.width * (0.5 + e) || abs(v * cos(a) - u * sin(a)) > t.height * (0.5 + e) { return false }
        }
        return true
    }
    /// A part of the same shape that is filled: smaller, and nearer to the middle when it would lose more than a third of its width.
    static func fitted(_ c: Part, _ angle: Double, _ t: CGSize) -> Part {
        if filled(c, angle, t) { return c }
        func part(_ s: Double, _ m: Double) -> Part { let w = c.w * s, h = c.h * s; return Part(x: 0.5 + (c.midX - 0.5) * m - w / 2, y: 0.5 + (c.midY - 0.5) * m - h / 2, w: w, h: h) }
        func most(_ ok: (Double) -> Bool) -> Double {
            var low = 0.0, high = 1.0
            for _ in 0..<40 { let m = (low + high) / 2; if ok(m) { low = m } else { high = m } }
            return low
        }
        let m = filled(part(0.66, 1), angle, t) ? 1 : most { filled(part(0.66, $0), angle, t) }
        return part(most { filled(part($0, m), angle, t) }, m)
    }

    /// Where a point of the shown result (0 to 1) lies in the original.
    func origin(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        let t = turned(size), a = angle * .pi / 180
        let u = (crop.x + p.x * crop.w - 0.5) * t.width, v = (crop.y + p.y * crop.h - 0.5) * t.height
        var x = (u * cos(a) + v * sin(a)) / t.width + 0.5, y = (v * cos(a) - u * sin(a)) / t.height + 0.5
        for _ in 0..<turns { (x, y) = (y, 1 - x) }
        if mirrored { x = 1 - x }
        return CGPoint(x: x, y: y)
    }
    /// The other way: where a point of the original is seen.
    func seen(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        let t = turned(size), a = angle * .pi / 180
        var x = mirrored ? 1 - p.x : p.x, y = p.y
        for _ in 0..<turns { (x, y) = (1 - y, x) }
        let u = (x - 0.5) * t.width, v = (y - 0.5) * t.height
        x = (u * cos(a) - v * sin(a)) / t.width + 0.5; y = (u * sin(a) + v * cos(a)) / t.height + 0.5
        return CGPoint(x: (x - crop.x) / crop.w, y: (y - crop.y) / crop.h)
    }
    /// The part of the original that lies under a part of the result. When the picture is straightened it is a little larger.
    func origin(_ c: Part, _ size: CGSize) -> Part? {
        let p = [CGPoint(x: c.x, y: c.y), CGPoint(x: c.x + c.w, y: c.y), CGPoint(x: c.x, y: c.y + c.h), CGPoint(x: c.x + c.w, y: c.y + c.h)].map { origin($0, size) }
        let x0 = max(0, p.map(\.x).min()!), x1 = min(1, p.map(\.x).max()!), y0 = max(0, p.map(\.y).min()!), y1 = min(1, p.map(\.y).max()!)
        return x1 > x0 && y1 > y0 ? Part(x: x0, y: y0, w: x1 - x0, h: y1 - y0) : nil
    }

    // MARK: Drawing

    /// Core Image counts from the bottom. `whole` leaves out the crop, for the screen where it is chosen.
    func apply(_ image: CIImage, whole: Bool = false) -> CIImage {
        let size = image.extent.size
        var i = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let all = CGRect(origin: .zero, size: size)
        for c in covers {
            let r = CGRect(x: c.part.x * size.width, y: (1 - c.part.y - c.part.h) * size.height, width: c.part.w * size.width, height: c.part.h * size.height).integral.intersection(all)
            guard !r.isEmpty else { continue }
            // A few large squares only: with small ones a text or a plate can be worked out again.
            let top = c.pixels ? i.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max(2, max(r.width, r.height) / 6), kCIInputCenterKey: CIVector(x: r.minX, y: r.minY)]).cropped(to: r)
                : CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: r)
            i = top.composited(over: i)
        }
        if mirrored { i = i.oriented(.upMirrored) }
        i = i.oriented([.up, .right, .down, .left][turns])
        let t = turned(size)
        if angle != 0 {
            let m = CGAffineTransform(translationX: t.width / 2, y: t.height / 2).rotated(by: -angle * .pi / 180).translatedBy(x: -t.width / 2, y: -t.height / 2)
            i = (whole ? i : i.clampedToExtent()).transformed(by: m)
        }
        var c = whole ? CGRect(origin: .zero, size: t) : cut(size)
        c.origin.y = t.height - c.maxY
        i = i.cropped(to: c).transformed(by: CGAffineTransform(translationX: -c.minX, y: -c.minY))
        return look.apply(i, CGRect(origin: .zero, size: c.size), size)
    }

    // MARK: Beside the picture

    static let suffix = ".bamboo"
    static func file(_ path: String) -> String { path + suffix }
    /// 0: there are none.
    static func stamp(_ path: String) -> Int {
        var st = stat()
        guard stat(file(path), &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return 0 }
        return max(1, st.st_mtimespec.tv_sec * 1000 + st.st_mtimespec.tv_nsec / 1_000_000)
    }
    struct Unknown: Error {}
    /// nil: none. Throws when the file is there and cannot be understood, as one of a newer version.
    static func read(_ path: String) throws -> Edits? {
        var st = stat()
        guard stat(file(path), &st) == 0 else { if errno == ENOENT { return nil }; throw Unknown() }
        guard (st.st_mode & S_IFMT) == S_IFREG, st.st_size < 1 << 20, let d = try? Data(contentsOf: URL(fileURLWithPath: file(path))), let e = try? JSONDecoder().decode(Edits.self, from: d) else { throw Unknown() }
        return e
    }
    /// Edits that do nothing take the file away. What cannot be understood is not written over.
    func write(_ path: String) throws {
        _ = try Self.read(path)
        let u = URL(fileURLWithPath: Self.file(path))
        if nothing { if FileManager.default.fileExists(atPath: u.path) { try FileManager.default.removeItem(at: u) }; return }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: u, options: .atomic)
    }
}

extension Edits.Look {
    /// The numbers are written down here and not left to filters of the system, so that another system can show the same picture.
    private static let red = 0.2126, green = 0.7152, blue = 0.0722

    /// Light as one curve over the encoded values. Goes on above 1, where a higher exposure puts what highlights can bring back.
    func curve(_ value: Double) -> Double {
        let h = highlights / 100, s = shadows / 100, c = contrast / 100
        var x = max(0, value)
        if h < 0 {      // the end of the range comes down in a soft bend that starts in the middle
            let k = 0.5, white = 1 - 0.5 * h, m = (white - k) / (1 - k)
            if x > k { let t = min(1, (x - k) / (white - k)); x = k + (1 - k) * (m * t + (1 - m) * t * t) }
        }
        x = min(1, x)
        var y = x
        if h > 0 { y += h * 0.95 * (1 - x) * x * x * x }
        y += s * (s > 0 ? 1.8 : 0.95) * x * (1 - x) * (1 - x) * (1 - x)
        y = min(1, max(0, y))
        return min(1, max(0, y + c * (c > 0 ? 0.9 : 1.2) * (y * y * (3 - 2 * y) - y)))
    }

    /// What each channel is multiplied by, in linear light. White keeps its brightness.
    var gains: (Double, Double, Double) {
        let w = warmth / 100, t = tint / 100
        let r = pow(2, 0.4 * w), g = pow(2, -0.25 * t), b = pow(2, -0.4 * w), k = pow(2, exposure) / (Self.red * r + Self.green * g + Self.blue * b)
        return (r * k, g * k, b * k)
    }

    /// `original` is the size of the uncut picture: sharpness then looks the same in a small and in a large copy of it.
    func apply(_ image: CIImage, _ area: CGRect, _ original: CGSize) -> CIImage {
        var i = image
        if exposure != 0 || warmth != 0 || tint != 0 || saturation != 0 {
            let (r, g, b) = gains, s = 1 + saturation / 100, (lr, lg, lb) = (Self.red * (1 - s), Self.green * (1 - s), Self.blue * (1 - s))
            i = i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: (lr + s) * r, y: lg * g, z: lb * b, w: 0), "inputGVector": CIVector(x: lr * r, y: (lg + s) * g, z: lb * b, w: 0),
                                                               "inputBVector": CIVector(x: lr * r, y: lg * g, z: (lb + s) * b, w: 0)])
        }
        if highlights != 0 || shadows != 0 || contrast != 0 || exposure > 0 {
            let n = 1024, top = 2.0
            var table = [Float](); table.reserveCapacity(n * 3)
            for k in 0..<n { let v = Float(curve(top * Double(k) / Double(n - 1))); table += [v, v, v] }
            i = i.applyingFilter("CIColorCurves", parameters: ["inputCurvesData": table.withUnsafeBytes { Data($0) }, "inputCurvesDomain": CIVector(x: 0, y: top), "inputColorSpace": CGColorSpace(name: CGColorSpace.displayP3)!])
        }
        if sharpness > 0 {
            i = i.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(0.3, max(original.width, original.height) / 2500), kCIInputIntensityKey: sharpness / 100 * 1.5])
        }
        return i.cropped(to: area)
    }

    /// A proposal from how light and dark is spread, 256 numbers from black to white of the picture without these settings.
    static func proposed(_ counts: [Int]) -> Edits.Look {
        var l = Edits.Look()
        let sum = counts.reduce(0, +)
        guard sum > 0, counts.count == 256 else { return l }
        func at(_ share: Double) -> Double { var n = 0; for (i, c) in counts.enumerated() { n += c; if Double(n) >= share * Double(sum) { return Double(i) / 255 } }; return 1 }
        let dark = at(0.02), middle = at(0.5), light = at(0.99)
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        // As light as the brightest places and the middle allow, half of the way to an even picture.
        let room = log2(linear(0.97) / max(0.01, linear(light))), wish = log2(linear(0.46) / max(0.01, linear(middle))) * 0.5
        l.exposure = (min(1.5, max(-0.7, min(wish, room + 0.35))) * 20).rounded() / 20
        if light > 0.97 || l.exposure > room { l.highlights = -(min(60, 20 + max(0, l.exposure - room) * 80)).rounded() }
        l.shadows = min(40, max(0, (0.22 - at(0.2)) * 200)).rounded()
        l.contrast = min(35, max(0, (0.75 - (light - dark)) * 60 + dark * 100)).rounded()
        l.saturation = 8
        return l
    }
}

/// Draws edited pictures. One context for all, it may be used from any thread.
enum Drawing {
    static let context = CIContext(options: [.workingFormat: CIFormat.RGBAh, .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!, .cacheIntermediates: false])
    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!, srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    static func image(_ source: CGImage, _ edits: Edits, whole: Bool = false) -> CGImage? {
        let i = edits.apply(CIImage(cgImage: source), whole: whole)
        return context.createCGImage(i, from: i.extent.integral, format: .BGRA8, colorSpace: p3)
    }
    /// How light and dark is spread before the settings of light.
    static func spread(_ source: CGImage, _ edits: Edits) -> [Int] {
        var plain = edits
        plain.look = .init()
        let i = plain.apply(CIImage(cgImage: source)), s = min(1, 200 / max(i.extent.width, i.extent.height)), small = i.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let w = max(1, Int(small.extent.width)), h = max(1, Int(small.extent.height))
        var bytes = [UInt8](repeating: 0, count: w * h * 4), counts = [Int](repeating: 0, count: 256)
        context.render(small, toBitmap: &bytes, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: srgb)
        for p in 0..<w * h { counts[min(255, Int(0.2126 * Double(bytes[p * 4]) + 0.7152 * Double(bytes[p * 4 + 1]) + 0.0722 * Double(bytes[p * 4 + 2])))] += 1 }
        return counts
    }
}
