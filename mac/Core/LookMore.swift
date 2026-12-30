import CoreImage
import Foundation

/// The settings that came with version 2 of the edits: curves, single colours, black and white, and what works on places of a picture.
extension Edits.Look {
    struct Point: Codable, Sendable, Equatable { var x = 0.0, y = 0.0 }
    /// Points from black to white over the encoded values. Empty: nothing is changed.
    struct Curves: Codable, Sendable, Equatable {
        var all: [Point] = [], red: [Point] = [], green: [Point] = [], blue: [Point] = []
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            func p(_ k: CodingKeys) throws -> [Point] { Self.sane(try c.decodeIfPresent([Point].self, forKey: k) ?? []) }
            all = try p(.all); red = try p(.red); green = try p(.green); blue = try p(.blue)
        }
        static let most = 16, near = 0.01
        static let straight = [Point(x: 0, y: 0), Point(x: 1, y: 1)]
        /// In order, within the square, and nothing at all when it is the straight line.
        static func sane(_ points: [Point]) -> [Point] {
            var out: [Point] = []
            for p in points.filter({ $0.x.isFinite && $0.y.isFinite }).map({ Point(x: min(1, max(0, $0.x)), y: min(1, max(0, $0.y))) }).sorted(by: { $0.x < $1.x }).prefix(most) where out.last.map({ p.x - $0.x >= near - 1e-9 }) ?? true { out.append(p) }
            return out.count < 2 || out.first!.x == 0 && out.last!.x == 1 && out.allSatisfy { abs($0.x - $0.y) < 1e-9 } ? [] : out
        }
        /// A smooth line through the points that never swings over them (Fritsch and Carlson). Before the first and after the last it is level.
        static func line(_ p: [Point]) -> @Sendable (Double) -> Double {
            guard p.count > 1 else { return { $0 } }
            let n = p.count, slope = (0..<n - 1).map { (p[$0 + 1].y - p[$0].y) / (p[$0 + 1].x - p[$0].x) }
            var m = (0..<n).map { i in i == 0 ? slope[0] : i == n - 1 ? slope[n - 2] : slope[i - 1] * slope[i] <= 0 ? 0 : (slope[i - 1] + slope[i]) / 2 }
            for i in 0..<n - 1 {
                if slope[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
                let a = m[i] / slope[i], b = m[i + 1] / slope[i], s = a * a + b * b
                if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * slope[i]; m[i + 1] = t * b * slope[i] }
            }
            let tangents = m
            return { x in
                if x <= p[0].x { return p[0].y }
                if x >= p[n - 1].x { return p[n - 1].y }
                var i = 0
                while x > p[i + 1].x { i += 1 }
                let h = p[i + 1].x - p[i].x, t = (x - p[i].x) / h, u = t * t, v = u * t
                let y = (2 * v - 3 * u + 1) * p[i].y + (v - 2 * u + t) * h * tangents[i] + (3 * u - 2 * v) * p[i + 1].y + (v - u) * h * tangents[i + 1]
                return min(1, max(0, y))
            }
        }
    }
    /// One of the eight colours, each -100 to 100.
    struct Shade: Codable, Sendable, Equatable { var hue = 0.0, saturation = 0.0, lightness = 0.0 }
    /// Where the eight lie on the circle of OKLCh, in degrees: red, orange, yellow, green, aqua, blue, purple, pink.
    static let hues = [29.0, 60, 105, 142, 195, 250, 300, 345]

    /// Whether version 1 could not say it.
    var isNew: Bool { abs(warmth) > 100 || abs(tint) > 100 || vibrance != 0 || clarity != 0 || dehaze != 0 || noise != 0 || vignette != 0 || mono || curves != Curves() || !shades.isEmpty }

    // MARK: Colour by colour

    /// How much each of the eight has of a colour. They sum up to one.
    static func shares(_ hue: Double) -> (Int, Int, Double) {
        var i = 7
        for k in 0..<7 where hue >= hues[k] && hue < hues[k + 1] { i = k }
        let next = (i + 1) % 8, wide = i == 7 ? hues[0] + 360 - hues[7] : hues[next] - hues[i], far = hue < hues[0] ? hue + 360 - hues[7] : hue - hues[i]
        return (i, next, (1 - cos(.pi * min(1, max(0, far / wide)))) / 2)
    }
    /// One colour in linear Display P3, worked out in OKLab so that the lightness stays when the colour changes.
    func shaded(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let l = cbrt(0.4813798 * r + 0.4621184 * g + 0.0565018 * b), m = cbrt(0.2288319 * r + 0.6532168 * g + 0.1179513 * b), s = cbrt(0.0839458 * r + 0.2241652 * g + 0.6918890 * b)
        var light = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, c = 0.0259040 * l + 0.7827717 * m - 0.8086757 * s
        var chroma = (a * a + c * c).squareRoot(), hue = atan2(c, a) * 180 / .pi
        if hue < 0 { hue += 360 }
        let colourful = { (t: Double) in t * t * (3 - 2 * t) }(min(1, chroma / 0.04))        // greys have no colour that could be meant
        if !shades.isEmpty {
            let (i, k, t) = Self.shares(hue), p = shades[i], q = shades[k]
            func mix(_ v: KeyPath<Shade, Double>) -> Double { (p[keyPath: v] * (1 - t) + q[keyPath: v] * t) / 100 * colourful }
            light = min(1, max(0, light * (1 + 0.35 * mix(\.lightness) * min(1, chroma / 0.1))))
            chroma *= 1 + mix(\.saturation)
            hue += 20 * mix(\.hue)
        }
        if vibrance != 0 {
            // Pale colours get more of it. Skin gets less, or faces turn orange.
            let pale = pow(max(0, 1 - chroma / 0.32), 2), off = abs(hue - 55), skin = vibrance > 0 ? 1 - 0.6 * exp(-off * off / 450) : 1
            chroma *= 1 + vibrance / 100 * pale * skin
        }
        if mono { chroma = 0 }
        func back(_ chroma: Double) -> (Double, Double, Double) {
            let a = chroma * cos(hue * .pi / 180), c = chroma * sin(hue * .pi / 180)
            let l = pow(light + 0.3963377774 * a + 0.2158037573 * c, 3), m = pow(light - 0.1055613458 * a - 0.0638541728 * c, 3), s = pow(light - 0.0894841775 * a - 1.2914855480 * c, 3)
            return (Self.home.0.0 * l + Self.home.0.1 * m + Self.home.0.2 * s, Self.home.1.0 * l + Self.home.1.1 * m + Self.home.1.2 * s, Self.home.2.0 * l + Self.home.2.1 * m + Self.home.2.2 * s)
        }
        func fits(_ c: (Double, Double, Double)) -> Bool { min(c.0, c.1, c.2) > -0.002 && max(c.0, c.1, c.2) < 1.002 }
        var out = back(chroma)
        if !fits(out) {     // less colour rather than another one
            var low = 0.0, high = chroma
            for _ in 0..<12 { let m = (low + high) / 2; if fits(back(m)) { low = m } else { high = m } }
            out = back(low)
        }
        return (min(1, max(0, out.0)), min(1, max(0, out.1)), min(1, max(0, out.2)))
    }
    /// The way back from the cones, the inverse of the three rows in `shaded`.
    private static let home: ((Double, Double, Double), (Double, Double, Double), (Double, Double, Double)) = {
        let (a, b, c, d, e, f, g, h, i) = (0.4813798, 0.4621184, 0.0565018, 0.2288319, 0.6532168, 0.1179513, 0.0839458, 0.2241652, 0.6918890)
        let n = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        return (((e * i - f * h) / n, (c * h - b * i) / n, (b * f - c * e) / n), ((f * g - d * i) / n, (a * i - c * g) / n, (c * d - a * f) / n), ((d * h - e * g) / n, (b * g - a * h) / n, (a * e - b * d) / n))
    }()

    static let side = 48
    private final class Kept: @unchecked Sendable { let lock = NSLock(); var tables: [(Edits.Look, Data)] = [] }
    private static let kept = Kept()
    /// All colours of `shaded` as a cube of encoded values. The last ones are kept: most changes are of the light.
    private var cube: Data {
        var key = Edits.Look()
        key.vibrance = vibrance; key.mono = mono; key.shades = shades
        if let d = Self.kept.lock.withLock({ Self.kept.tables.first { $0.0 == key }?.1 }) { return d }
        let n = Self.side, look = key, steps = (0..<n).map { Self.linear(Double($0) / Double(n - 1)) }
        let table = [Float](unsafeUninitializedCapacity: n * n * n * 4) { out, count in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: n) { b in
                var i = b * n * n * 4
                for g in 0..<n { for r in 0..<n {
                    let c = look.shaded(steps[r], steps[g], steps[b])
                    out[i] = Float(Self.encoded(c.0)); out[i + 1] = Float(Self.encoded(c.1)); out[i + 2] = Float(Self.encoded(c.2)); out[i + 3] = 1
                    i += 4
                } }
            }
            count = n * n * n * 4
        }
        let d = table.withUnsafeBytes { Data($0) }
        Self.kept.lock.withLock { Self.kept.tables.insert((key, d), at: 0); if Self.kept.tables.count > 4 { Self.kept.tables.removeLast() } }
        return d
    }
    static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func encoded(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }

    func coloured(_ i: CIImage) -> CIImage {
        guard vibrance != 0 || mono || !shades.isEmpty else { return i }
        return i.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": Self.side, "inputCubeData": cube, "inputColorSpace": Drawing.p3])
    }

    // MARK: Place by place. `long` is the long side of the uncut picture, so that a small copy looks like a large one.

    func cleaned(_ i: CIImage, _ long: Double) -> CIImage {
        guard noise > 0, let k = Kernels.all?.noise else { return i }
        let step = long / 5000, far = 3 * step + 2
        return k.apply(extent: i.extent, roiCallback: { _, r in r.insetBy(dx: -far, dy: -far) }, arguments: [i.clampedToExtent(), step, noise / 100]) ?? i
    }
    func cleared(_ i: CIImage, _ long: Double) -> CIImage {
        guard dehaze != 0, let all = Kernels.all else { return i }
        // Haze lifts the darkest channel of every place.
        guard let dark = all.dark.apply(extent: i.extent, arguments: [i]) else { return i }
        let wide = max(3, Int(long / 80) | 1)
        let veil = dark.clampedToExtent().applyingFilter("CIMorphologyRectangleMinimum", parameters: ["inputWidth": wide, "inputHeight": wide]).applyingGaussianBlur(sigma: max(1, long / 50)).cropped(to: i.extent)
        return all.haze.apply(extent: i.extent, arguments: [i, veil, dehaze / 100]) ?? i
    }
    func clarified(_ i: CIImage, _ long: Double) -> CIImage {
        guard clarity != 0, let all = Kernels.all, let light = all.light.apply(extent: i.extent, arguments: [i]) else { return i }
        return all.clarity.apply(extent: i.extent, arguments: [i, light.clampedToExtent().applyingGaussianBlur(sigma: max(1, long / 70)).cropped(to: i.extent), clarity / 100]) ?? i
    }
    /// Counts from the middle of what is left after the crop.
    func framed(_ i: CIImage, _ area: CGRect) -> CIImage {
        guard vignette != 0, let k = Kernels.all?.vignette else { return i }
        return k.apply(extent: area, arguments: [i, CIVector(x: area.midX, y: area.midY), CIVector(x: max(1, area.width / 2), y: max(1, area.height / 2)), vignette / 100]) ?? i
    }

    // MARK: Grey

    /// Warmth and tint that make this colour grey, in linear light.
    static func balance(_ r: Double, _ g: Double, _ b: Double) -> (warmth: Double, tint: Double)? {
        guard min(r, g, b) > 0.004, max(r, g, b) < 0.97 else { return nil }       // too dark to tell, or cut off at the top
        func n(_ v: Double) -> Double { min(200, max(-200, (v * 100).rounded())) }
        return (n(log2(b / r) / 0.8), n(log2(g / (r * b).squareRoot()) / 0.25))
    }
}

/// Small programs for the graphics chip. They are made at the first use, from the text here: nothing else is needed to build the app.
private struct Kernels {
    let noise: CIKernel, dark: CIColorKernel, haze: CIColorKernel, light: CIColorKernel, clarity: CIColorKernel, vignette: CIColorKernel
    static let all: Kernels? = {
        guard let k = try? CIKernel.kernels(withMetalString: text) else { return nil }
        func colour(_ n: String) -> CIColorKernel? { k.first { $0.name == n } as? CIColorKernel }
        guard let noise = k.first(where: { $0.name == "cleaned" }), let dark = colour("darkest"), let haze = colour("dehazed"), let light = colour("lightness"), let clarity = colour("clarified"), let vignette = colour("framed") else { return nil }
        return Kernels(noise: noise, dark: dark, haze: haze, light: light, clarity: clarity, vignette: vignette)
    }()
    static let text = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    static float3 enc(float3 v) { v = max(v, 0.0); return select(1.055 * pow(v, 1.0 / 2.4) - 0.055, v * 12.92, v <= 0.0031308); }
    static float3 lin(float3 v) { v = max(v, 0.0); return select(pow((v + 0.055) / 1.055, 2.4), v / 12.92, v <= 0.04045); }
    static float3 plain(float4 s) { return s.a > 0.0 ? s.rgb / s.a : s.rgb; }
    static float luma(float3 v) { return dot(v, float3(0.2126, 0.7152, 0.0722)); }

    // The mean of the places around that are alike. Specks of colour are taken further than those of light, which are also detail.
    [[ stitchable ]] float4 cleaned(coreimage::sampler s, float step, float amount, coreimage::destination d) {
        float4 here = s.sample(s.transform(d.coord()));
        float3 c = enc(plain(here));
        float y = luma(c), sy = 0.012 + 0.06 * amount, sc = 0.03 + 0.12 * amount, sumY = 0.0, sumC = 0.0, light = 0.0;
        float3 off = c - y, colour = float3(0.0);
        for (int j = -3; j <= 3; j++) for (int i = -3; i <= 3; i++) {
            float3 q = enc(plain(s.sample(s.transform(d.coord() + float2(i, j) * step))));
            float z = luma(q), near = exp(-float(i * i + j * j) / 9.0), e = z - y;
            float3 o = q - z;
            float wy = near * exp(-e * e / (2.0 * sy * sy)), wc = near * exp(-e * e / (2.0 * sc * sc) - dot(o - off, o - off) / (2.0 * sc * sc));
            light += wy * z; sumY += wy; colour += wc * o; sumC += wc;
        }
        float3 r = lin(mix(y, light / sumY, min(1.0, amount * 1.5)) + mix(off, colour / sumC, min(1.0, amount * 3.0)));
        return float4(r * here.a, here.a);
    }
    [[ stitchable ]] float4 darkest(coreimage::sample_t s) { float3 c = enc(plain(s)); return float4(float3(min(1.0, min(c.r, min(c.g, c.b)))), 1.0); }
    [[ stitchable ]] float4 dehazed(coreimage::sample_t s, coreimage::sample_t v, float amount) {
        float3 c = enc(plain(s));
        if (amount > 0.0) { float veil = amount * 0.8 * v.r * (1.0 - 0.5 * v.r); c = (c - veil) / (1.0 - veil); }
        else { float veil = -amount * 0.5; c = c * (1.0 - veil) + veil * 0.9; }
        return float4(lin(c) * s.a, s.a);
    }
    [[ stitchable ]] float4 lightness(coreimage::sample_t s) { return float4(float3(luma(enc(plain(s)))), 1.0); }
    [[ stitchable ]] float4 clarified(coreimage::sample_t s, coreimage::sample_t around, float amount) {
        float3 c = enc(plain(s));
        float y = luma(c), e = y - around.r, middle = clamp(4.0 * y * (1.0 - y), 0.0, 1.0);
        float z = max(0.0, y + amount * 0.9 * middle * e / (1.0 + 3.0 * abs(e)));
        return float4(lin(c * (y > 0.0001 ? z / y : 1.0)) * s.a, s.a);
    }
    [[ stitchable ]] float4 framed(coreimage::sample_t s, float2 middle, float2 half_, float amount, coreimage::destination d) {
        float r = length((d.coord() - middle) / half_) / 1.41421356;
        return float4(s.rgb * exp2(amount * 1.6 * smoothstep(0.3, 1.0, r)), s.a);
    }
    """
}
