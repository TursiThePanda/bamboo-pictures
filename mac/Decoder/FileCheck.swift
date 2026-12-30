import AVFoundation
import Foundation
import ImageIO
import VideoToolbox

/// Whether the data of a picture or a video are whole. ImageIO does not tell: a JPEG, HEIC or PNG that is cut, overwritten or
/// full of zeros still gives a picture, partly grey. So the data are walked through here, and videos are decoded to their end.
/// JPEG and HEIC hold no sums: a changed bit that still makes sense changes a few pixels and nobody can know. PNG has sums.
enum FileCheck {
    enum Verdict: String, Sendable {
        case whole          // all data were gone through and fit
        case opens          // it opens and nothing is missing, but the format gives no way to tell more
        case damaged
        case unknown        // this Mac cannot read the kind
    }

    static let videos: Set<String> = ["mov", "mp4", "m4v", "3gp", "mts", "m2ts", "avi", "mpg", "mpeg"]
    static let raw: Set<String> = ["dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "sr2", "srf", "raf", "orf", "rw2", "rwl", "pef", "srw", "3fr", "fff", "iiq", "dcr", "erf", "mrw"]
    /// Raw formats that were not tried with real files: what looks wrong here may only be a habit of the maker.
    private static let untried = raw.subtracting(["dng", "cr2"])

    /// `kind` is the ending of the name in small letters.
    static func check(_ file: FileHandle, kind: String) -> Verdict {
        if videos.contains(kind) { return video(file, kind: kind) }
        guard let data = ImageDecoding.map(file) else { return .damaged }
        let found = data.withUnsafeBytes { structure(Bytes($0)) }
        if untried.contains(kind) { return found == .damaged || ImageDecoding.decode(file, maxPixels: 512, fromImageAlways: true) == nil ? .unknown : .opens }
        if found == .damaged { return .damaged }
        // The walk knows nothing about colours and the like, so the picture has to open too.
        guard ImageDecoding.decode(file, maxPixels: 512, fromImageAlways: true) != nil else { return raw.contains(kind) ? .unknown : .damaged }
        return found
    }

    private static func structure(_ b: Bytes) -> Verdict {
        if b.starts([0xFF, 0xD8]) { return jpegs(b) }
        if b.starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return png(b) }
        if b.tag(4) == "ftyp" { return boxesFit(b) ? heic(b) : .damaged }
        if b.starts([0x49, 0x49]) || b.starts([0x4D, 0x4D]) { return tiff(b) }
        if b.tag(0) == "RIFF", b.count >= 12 { return Int(b.u32(4, little: true)) + 8 <= b.count ? .opens : .damaged }
        if b.starts([0x42, 0x4D]), b.count >= 14 { let n = Int(b.u32(2, little: true)); return n <= b.count || n == 0 ? .opens : .damaged }
        if b.tag(0) == "GIF8" { return b.last(where: { $0 != 0 }) == 0x3B ? .opens : .damaged }
        return .opens
    }

    /// Bytes that answer 0 behind their end, so a crafted length can at worst give a wrong verdict.
    struct Bytes {
        let p: UnsafeRawBufferPointer
        init(_ p: UnsafeRawBufferPointer) { self.p = p }
        var count: Int { p.count }
        subscript(_ i: Int) -> UInt8 { i >= 0 && i < p.count ? p[i] : 0 }
        func u16(_ i: Int, little: Bool = false) -> Int { little ? Int(self[i]) | Int(self[i + 1]) << 8 : Int(self[i]) << 8 | Int(self[i + 1]) }
        func u32(_ i: Int, little: Bool = false) -> UInt32 { little ? UInt32(u16(i, little: true)) | UInt32(u16(i + 2, little: true)) << 16 : UInt32(u16(i)) << 16 | UInt32(u16(i + 2)) }
        func number(_ i: Int, _ size: Int) -> Int { var v: UInt64 = 0; for k in 0..<max(0, min(8, size)) { v = v << 8 | UInt64(self[i + k]) }; return v > UInt64(Int.max) ? Int.max : Int(v) }
        func tag(_ i: Int) -> String { String(decoding: (0..<4).map { self[i + $0] }, as: UTF8.self) }
        func starts(_ s: [UInt8]) -> Bool { count >= s.count && s.indices.allSatisfy { p[$0] == s[$0] } }
        func part(_ from: Int, _ length: Int) -> Bytes? { from >= 0 && length >= 0 && from <= count && length <= count - from ? Bytes(UnsafeRawBufferPointer(rebasing: p[from..<from + length])) : nil }
        func last(where ok: (UInt8) -> Bool) -> UInt8? { p.last(where: ok) }
    }

    // MARK: JPEG

    /// The picture, and those that stand right behind it, such as the gain map of a phone.
    private static func jpegs(_ b: Bytes) -> Verdict {
        var at = 0, out = Verdict.whole
        repeat {
            guard let rest = b.part(at, b.count - at) else { break }
            let (v, end) = jpeg(rest)
            if v != .whole { out = v; break }
            at += end
        } while b[at] == 0xFF && b[at + 1] == 0xD8 && b[at + 2] == 0xFF
        return out
    }

    private struct Codes {
        /// For the next 16 bits: length of the code in the upper byte, its value in the lower. 0 is no code.
        var table = [UInt16](repeating: 0, count: 65536)
        init?(_ b: Bytes, _ at: Int) {
            var code = 0, k = at + 16
            for length in 1...16 {
                for _ in 0..<Int(b[at + length - 1]) {
                    let first = code << (16 - length), n = 1 << (16 - length)
                    guard first + n <= 65536 else { return nil }
                    let v = UInt16(length) << 8 | UInt16(b[k])
                    for i in first..<first + n { table[i] = v }
                    code += 1; k += 1
                }
                code <<= 1
            }
        }
    }
    /// The bits of one part of a scan, up to the next marker.
    private struct Bits {
        let b: Bytes
        var at: Int, held: UInt64 = 0, n = 0, lent = 0       // lent: bits that were not in the file
        init(_ b: Bytes, _ at: Int) { self.b = b; self.at = at }
        @inline(__always) mutating func fill() {
            while n <= 48 {
                var v: UInt8 = 0
                if at < b.count, b.p[at] != 0xFF { v = b.p[at]; at += 1 }
                else if at + 1 < b.count, b.p[at + 1] == 0 { v = 0xFF; at += 2 }
                else { lent += 8 }
                held = held << 8 | UInt64(v); n += 8
            }
        }
        var over: Bool { lent > n }
        var spare: Int { max(0, n - lent) }
        @inline(__always) mutating func take(_ k: Int) -> Int { if k == 0 { return 0 }; if n < k { fill() }; n -= k; return Int(truncatingIfNeeded: held >> UInt64(n)) & (1 << k - 1) }
        /// -1 when no code fits.
        @inline(__always) mutating func code(_ t: UnsafeBufferPointer<UInt16>) -> Int {
            if n < 16 { fill() }
            let v = t[Int(truncatingIfNeeded: held >> UInt64(n - 16)) & 0xFFFF]
            if v == 0 { return -1 }
            n -= Int(v >> 8)
            return Int(v & 0xFF)
        }
    }
    private struct Part { var id: UInt8, h: Int, v: Int, wide = 0, blocksWide = 0, blocksHigh = 0, filled: [UInt64] = [], bits = 0 }

    /// Also the place behind it.
    private static func jpeg(_ b: Bytes) -> (Verdict, Int) {
        var at = 2, parts: [Part] = [], dc = [Codes?](repeating: nil, count: 4), ac = dc
        var sof: UInt8 = 0, w = 0, h = 0, hmax = 1, vmax = 1, interval = 0, scans = 0
        while true {
            while at < b.count, b[at] != 0xFF { return (.damaged, at) }
            while b[at + 1] == 0xFF { at += 1; if at >= b.count { return (.damaged, at) } }
            guard at + 1 < b.count else { return (.damaged, at) }       // it ends without its mark of the end
            let m = b[at + 1]
            at += 2
            if m == 0xD9 {
                // Every coefficient of a progressive picture has to come.
                return (scans == 0 ? .damaged : .whole, at)
            }
            if m == 0x01 || (0xD0...0xD7).contains(m) { continue }
            let length = b.u16(at), end = at + length
            guard length >= 2, end <= b.count else { return (.damaged, at) }
            switch m {
            case 0xC0...0xC3 where parts.isEmpty:
                sof = m; h = b.u16(at + 3); w = b.u16(at + 5)
                let n = Int(b[at + 7])
                guard w > 0, (1...4).contains(n), length >= 8 + 3 * n else { return (.damaged, at) }
                if h == 0 { return (.opens, at) }       // the height comes later in the file, which nobody writes
                for i in 0..<n { let s = b[at + 9 + 3 * i]; parts.append(Part(id: b[at + 8 + 3 * i], h: Int(s >> 4), v: Int(s & 15))) }
                guard parts.allSatisfy({ (1...4).contains($0.h) && (1...4).contains($0.v) }) else { return (.damaged, at) }
                hmax = parts.map(\.h).max()!; vmax = parts.map(\.v).max()!
                for i in parts.indices {
                    let unit = sof == 0xC3 ? 1 : 8
                    parts[i].blocksWide = ((w * parts[i].h + hmax - 1) / hmax + unit - 1) / unit
                    parts[i].blocksHigh = ((h * parts[i].v + vmax - 1) / vmax + unit - 1) / unit
                    parts[i].wide = (w + unit * hmax - 1) / (unit * hmax) * parts[i].h
                    if sof == 0xC2 {
                        let high = (h + 8 * vmax - 1) / (8 * vmax) * parts[i].v
                        guard parts[i].wide * high <= 1 << 26 else { return (.opens, at) }
                        parts[i].filled = Array(repeating: 0, count: parts[i].wide * high)
                    }
                }
            case 0xC5...0xC7, 0xC9...0xCB, 0xCD...0xCF: return (.opens, at)      // arithmetic and layered ones
            case 0xC4:
                var k = at + 2
                while k < end {
                    let id = Int(b[k] & 15), n = (1...16).reduce(0) { $0 + Int(b[k + $1]) }
                    guard id < 4, b[k] >> 4 < 2, k + 17 + n <= end, let c = Codes(b, k + 1) else { return (.damaged, at) }
                    if b[k] >> 4 == 0 { dc[id] = c } else { ac[id] = c }
                    k += 17 + n
                }
            case 0xDD: interval = b.u16(at + 2)
            case 0xDA:
                let n = Int(b[at + 2])
                guard !parts.isEmpty, (1...parts.count).contains(n), length >= 6 + 2 * n else { return (.damaged, at) }
                var used: [(part: Int, dc: Int, ac: Int)] = []
                for i in 0..<n {
                    guard let p = parts.firstIndex(where: { $0.id == b[at + 3 + 2 * i] }) else { return (.damaged, at) }
                    let t = b[at + 4 + 2 * i]
                    guard t >> 4 < 4, t & 15 < 4 else { return (.damaged, at) }
                    used.append((p, Int(t >> 4), Int(t & 15)))
                }
                let from = Int(b[at + 3 + 2 * n]), to = Int(b[at + 4 + 2 * n]), high = Int(b[at + 5 + 2 * n] >> 4)
                guard let next = scan(b, end, &parts, used, dc, ac, sof, (w + (sof == 0xC3 ? hmax : 8 * hmax) - 1) / (sof == 0xC3 ? hmax : 8 * hmax), (h + (sof == 0xC3 ? vmax : 8 * vmax) - 1) / (sof == 0xC3 ? vmax : 8 * vmax), interval, from, to, high) else { return (.damaged, end) }
                scans += 1
                at = next
                continue
            default: break
            }
            at = end
        }
    }

    /// Goes through the codes of one scan. nil when they do not fit, otherwise the place of the next marker.
    private static func scan(_ b: Bytes, _ start: Int, _ parts: inout [Part], _ used: [(part: Int, dc: Int, ac: Int)], _ dc: [Codes?], _ ac: [Codes?], _ sof: UInt8,
                             _ across: Int, _ down: Int, _ interval: Int, _ from: Int, _ to: Int, _ high: Int) -> Int? {
        let progressive = sof == 0xC2, lossless = sof == 0xC3
        if progressive { guard from <= to, to < 64, from == 0 ? to == 0 : used.count == 1 else { return nil } }
        for u in used {
            if (!progressive || from == 0 && high == 0), dc[u.dc] == nil { return nil }
            if !lossless, !progressive || from > 0, ac[u.ac] == nil { return nil }
        }
        let single = used.count == 1, first = parts[used[0].part]
        let units = single ? first.blocksWide * first.blocksHigh : across * down
        let none = [UInt16](repeating: 0, count: 65536)
        var bits = Bits(b, start), run = 0, restart = 0, until = interval > 0 ? interval : Int.max
        for n in used.indices {      // a scan of a part keeps what the earlier ones filled
            parts[used[n].part].bits = 0
        }

        /// One block. False when a code does not exist or leads out of the block.
        @inline(__always) func block(_ d: UnsafeBufferPointer<UInt16>, _ a: UnsafeBufferPointer<UInt16>, _ filled: UnsafeMutablePointer<UInt64>?) -> Bool {
            if lossless { let s = bits.code(d); if s < 0 || s > 16 { return false }; if s < 16 { _ = bits.take(s) }; return true }
            if !progressive {
                let s = bits.code(d)
                if s < 0 || s > 15 { return false }
                _ = bits.take(s)
                var k = 1
                while k < 64 {
                    let c = bits.code(a)
                    if c < 0 { return false }
                    let r = c >> 4, s = c & 15
                    if s == 0 { if r < 15 { break }; k += 16; continue }
                    k += r
                    if k > 63 { return false }
                    _ = bits.take(s)
                    k += 1
                }
                return true
            }
            guard let filled else { return false }
            if from == 0 {
                if high > 0 { _ = bits.take(1); return true }
                let s = bits.code(d)
                if s < 0 || s > 15 { return false }
                _ = bits.take(s)
                return true
            }
            if high == 0 {
                if run > 0 { run -= 1; return true }
                var k = from
                while k <= to {
                    let c = bits.code(a)
                    if c < 0 { return false }
                    let r = c >> 4, s = c & 15
                    if s == 0 { if r < 15 { run = 1 << r + bits.take(r) - 1; break }; k += 16; continue }
                    k += r
                    if k > to { return false }
                    _ = bits.take(s)
                    filled.pointee |= 1 << UInt64(k)
                    k += 1
                }
                return true
            }
            // Coefficients that are there get one more bit, in between new ones come.
            var k = from
            if run == 0 {
                while k <= to {
                    let c = bits.code(a)
                    if c < 0 { return false }
                    var r = c >> 4
                    let s = c & 15
                    if s > 1 { return false }
                    if s == 0 { if r < 15 { run = 1 << r + bits.take(r); break } } else { _ = bits.take(1) }
                    while k <= to {
                        if filled.pointee >> UInt64(k) & 1 != 0 { _ = bits.take(1) } else { if r == 0 { break }; r -= 1 }
                        k += 1
                    }
                    if s == 1 { if k > to { return false }; filled.pointee |= 1 << UInt64(k) }
                    k += 1
                }
            }
            if run > 0 {
                while k <= to { if filled.pointee >> UInt64(k) & 1 != 0 { _ = bits.take(1) }; k += 1 }
                run -= 1
            }
            return true
        }

        for unit in 0..<units {
            if unit == until {
                guard !bits.over, bits.spare < 8, let next = marker(b, bits.at), b[next + 1] == 0xD0 + UInt8(restart) else { return nil }
                bits = Bits(b, next + 2)
                restart = (restart + 1) & 7; run = 0; until += interval
            }
            for u in used {
                let p = parts[u.part].h, q = parts[u.part].v, wide = parts[u.part].wide
                let ok = (dc[u.dc]?.table ?? none).withUnsafeBufferPointer { d in (ac[u.ac]?.table ?? none).withUnsafeBufferPointer { a in
                    parts[u.part].filled.withUnsafeMutableBufferPointer { f -> Bool in
                        if single {
                            let place = unit / first.blocksWide * wide + unit % first.blocksWide
                            return block(d, a, progressive ? f.baseAddress.map { $0 + place } : nil)
                        }
                        for y in 0..<q { for x in 0..<p {
                            let place = (unit / across * q + y) * wide + unit % across * p + x
                            if !block(d, a, progressive ? f.baseAddress.map { $0 + place } : nil) { return false }
                        } }
                        return true
                    }
                } }
                if !ok { return nil }
            }
            if bits.over { return nil }
        }
        // Data that are left over mean that the codes went astray before.
        guard bits.spare < 8 + 16, let next = marker(b, bits.at) else { return nil }
        return next
    }
    /// The marker here, behind at most a few bytes of filling.
    private static func marker(_ b: Bytes, _ at: Int) -> Int? {
        var k = at
        while k + 1 < b.count, k - at < 4 {
            if b[k] == 0xFF, b[k + 1] != 0 { while b[k + 1] == 0xFF { k += 1; if k + 1 >= b.count { return nil } }; return k }
            k += 1
        }
        return nil
    }

    // MARK: PNG

    private static let sums: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 != 0 ? 0xEDB8_8320 ^ c >> 1 : c >> 1 } }
    private static func png(_ b: Bytes) -> Verdict {
        var at = 8
        while at + 12 <= b.count {
            let n = Int(b.u32(at))
            guard let part = b.part(at + 4, n + 4), at + 12 + n <= b.count else { return .damaged }
            let sum = sums.withUnsafeBufferPointer { t in part.p.reduce(UInt32.max) { t[Int(($0 ^ UInt32($1)) & 255)] ^ $0 >> 8 } } ^ UInt32.max
            if sum != b.u32(at + 8 + n) { return .damaged }
            if b.tag(at + 4) == "IEND" { return .whole }
            at += 12 + n
        }
        return .damaged
    }

    // MARK: TIFF and the raw formats made of it

    private static func tiff(_ b: Bytes) -> Verdict {
        let little = b[0] == 0x49
        if b.u16(2, little: little) == 43 { return .opens }     // the large kind
        var todo = [Int(b.u32(4, little: little))], seen: Set<Int> = [], checked = 0, plain = 0
        while let at = todo.popLast() {
            if at == 0 || !seen.insert(at).inserted { continue }
            if seen.count > 200 { break }
            let n = b.u16(at, little: little)
            guard at + 2 + 12 * n <= b.count else { return .damaged }
            var tags: [Int: [Int]] = [:]
            for i in 0..<n {
                let e = at + 2 + 12 * i, tag = b.u16(e, little: little), type = b.u16(e + 2, little: little), many = Int(b.u32(e + 4, little: little))
                guard [0x103, 0x111, 0x117, 0x144, 0x145, 0x14A, 0x201, 0x202].contains(tag), type == 3 || type == 4 || type == 13, many <= 1 << 20 else { continue }
                let size = type == 3 ? 2 : 4, from = many * size <= 4 ? e + 8 : Int(b.u32(e + 8, little: little))
                guard from + many * size <= b.count else { return .damaged }
                tags[tag] = (0..<many).map { type == 3 ? b.u16(from + 2 * $0, little: little) : Int(b.u32(from + 4 * $0, little: little)) }
            }
            todo += tags[0x14A] ?? []
            todo.append(Int(b.u32(at + 2 + 12 * n, little: little)))
            for (places, lengths) in [(0x111, 0x117), (0x144, 0x145), (0x201, 0x202)] {
                guard let p = tags[places], let l = tags[lengths], p.count == l.count else { continue }
                for (from, length) in zip(p, l) where length > 0 {
                    guard let part = b.part(from, length) else { return .damaged }
                    // Old and new JPEG, and the lossy one of DNG
                    if part.starts([0xFF, 0xD8, 0xFF]) {
                        switch jpeg(part).0 { case .damaged: return .damaged; case .whole: checked += length; default: plain += length }
                    } else { plain += length }
                }
            }
        }
        // Small pictures in it say nothing about the large one.
        return checked > 0 && plain < checked / 4 ? .whole : .opens
    }

    // MARK: HEIC, AVIF, CR3 and videos: boxes in boxes

    private struct Box { let type: String, at: Int, end: Int }
    /// nil when a box is longer than what it lies in.
    private static func boxes(_ b: Bytes, _ from: Int, _ to: Int) -> [Box]? {
        var at = from, out: [Box] = []
        while at < to {
            if to - at < 8 { return (at..<to).allSatisfy { b[$0] == 0 } ? out : nil }
            var n = Int(b.u32(at)), head = 8
            let type = b.tag(at + 4)
            if n == 1 { n = b.number(at + 8, 8); head = 16 }
            if n == 0 { n = to - at }
            guard n >= head, n <= to - at, out.count < 100_000 else { return nil }
            out.append(Box(type: type, at: at + head, end: at + n))
            at += n
        }
        return out
    }
    private static func boxesFit(_ b: Bytes) -> Bool { boxes(b, 0, b.count) != nil }

    /// Pictures of HEIC are single frames of HEVC, and the decoder of videos tells when one is broken.
    private static func heic(_ b: Bytes) -> Verdict {
        guard let top = boxes(b, 0, b.count) else { return .damaged }
        guard let meta = top.first(where: { $0.type == "meta" }), let inside = boxes(b, meta.at + 4, meta.end) else { return .opens }
        func one(_ t: String) -> Box? { inside.first { $0.type == t } }
        guard let iinf = one("iinf"), let iloc = one("iloc"), let iprp = one("iprp"), let props = boxes(b, iprp.at, iprp.end), let ipco = props.first(where: { $0.type == "ipco" }), let own = boxes(b, ipco.at, ipco.end),
              let infos = boxes(b, iinf.at + (b[iinf.at] == 0 ? 6 : 8), iinf.end) else { return .opens }
        var frames: Set<Int> = []
        for i in infos where i.type == "infe" && b[i.at] >= 2 {
            let long = b[i.at] == 3, id = b.number(i.at + 4, long ? 4 : 2)
            if b.tag(i.at + (long ? 10 : 8)) == "hvc1" { frames.insert(id) }
        }
        if frames.isEmpty { return .opens }
        // Which description belongs to which picture
        var described: [Int: Int] = [:]
        for m in props where m.type == "ipma" {
            let v = b[m.at], wide = b[m.at + 3] & 1 != 0
            var k = m.at + 8
            for _ in 0..<min(1 << 16, Int(b.u32(m.at + 4))) where k < m.end {
                let id = b.number(k, v == 0 ? 2 : 4), n = Int(b[k + (v == 0 ? 2 : 4)])
                k += v == 0 ? 3 : 5
                for _ in 0..<n {
                    let p = (wide ? b.u16(k) & 0x7FFF : Int(b[k] & 0x7F)) - 1
                    if own.indices.contains(p), own[p].type == "hvcC" { described[id] = p }
                    k += wide ? 2 : 1
                }
            }
        }
        // Where the data are
        let v = b[iloc.at], sizes = b.u16(iloc.at + 4), o = sizes >> 12, l = sizes >> 8 & 15, base = sizes >> 4 & 15, x = v > 0 ? sizes & 15 : 0
        let idat = one("idat")
        var k = iloc.at + 6, places: [Int: [(Int, Int)]] = [:]
        let many = b.number(k, v < 2 ? 2 : 4)
        k += v < 2 ? 2 : 4
        for _ in 0..<min(many, 1 << 16) where k < iloc.end {
            let id = b.number(k, v < 2 ? 2 : 4); k += v < 2 ? 2 : 4
            var way = 0
            if v > 0 { way = b.u16(k) & 15; k += 2 }
            k += 2
            let start = b.number(k, base); k += base
            let n = b.u16(k); k += 2
            for _ in 0..<n where k < iloc.end {
                k += x
                let from = b.number(k, o), length = b.number(k + o, l)
                k += o + l
                guard way < 2, start < 1 << 40, from < 1 << 40 else { return .opens }
                let at = (way == 1 ? idat?.at ?? 0 : 0) + start + from
                guard b.part(at, length) != nil else { return .damaged }
                places[id, default: []].append((at, length))
            }
        }
        var checked = 0, left = 0
        for (p, ids) in Dictionary(grouping: frames.filter { described[$0] != nil && places[$0] != nil }, by: { described[$0]! }) {
            guard let d = Frames(b, own[p].at, own[p].end) else { left += ids.count; continue }
            for id in ids.sorted() {
                var data = Data()
                for (at, n) in places[id]! { data.append(contentsOf: b.part(at, n)!.p) }
                if data.isEmpty || !d.decodes(data) { return .damaged }
                checked += 1
            }
        }
        // A gain map or a small picture that cannot be decoded this way leaves the picture itself checked.
        return checked > 0 && left < checked ? .whole : .opens
    }

    /// A decoder of single HEVC frames that share one description.
    private final class Frames {
        private let format: CMVideoFormatDescription, session: VTDecompressionSession
        init?(_ b: Bytes, _ at: Int, _ end: Int) {
            var k = at + 23, sets: [[UInt8]] = []
            let size = Int(b[at + 21] & 3) + 1
            for _ in 0..<b[at + 22] {
                let n = b.u16(k + 1); k += 3
                for _ in 0..<n { let l = b.u16(k); guard k + 2 + l <= end, let s = b.part(k + 2, l), l > 0 else { return nil }; sets.append(Array(s.p)); k += 2 + l }
            }
            guard sets.count >= 3, sets.count < 64 else { return nil }
            var f: CMFormatDescription?
            let flat = sets.map { s in let p = UnsafeMutablePointer<UInt8>.allocate(capacity: s.count); p.initialize(from: s, count: s.count); return p }
            defer { flat.forEach { $0.deallocate() } }
            guard CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: sets.count, parameterSetPointers: flat.map { UnsafePointer($0) }, parameterSetSizes: sets.map(\.count),
                                                                      nalUnitHeaderLength: Int32(size), extensions: nil, formatDescriptionOut: &f) == noErr, let f else { return nil }
            var s: VTDecompressionSession?
            guard VTDecompressionSessionCreate(allocator: nil, formatDescription: f, decoderSpecification: nil, imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &s) == noErr, let s else { return nil }
            format = f; session = s
        }
        deinit { VTDecompressionSessionInvalidate(session) }
        func decodes(_ data: Data) -> Bool {
            var block: CMBlockBuffer?, sample: CMSampleBuffer?, size = data.count
            guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
                  data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }) == noErr,
                  CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return false }
            let got = Answer()
            let sent = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, flags, image, _, _ in got.good = status == noErr && image != nil && !flags.contains(.frameDropped) }
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            return sent == noErr && got.good
        }
    }
    private final class Answer: @unchecked Sendable { var good = false; var tracks: [AVAssetTrack]?; var error: Error? }

    // MARK: Videos

    /// Every frame and all sound are decoded.
    private static func video(_ file: FileHandle, kind: String) -> Verdict {
        let boxed = ["mov", "mp4", "m4v", "3gp"].contains(kind)
        if boxed {
            // A film that was cut at its end can still begin to play.
            var st = stat()
            guard fstat(file.fileDescriptor, &st) == 0, st.st_size > 0, filmFits(file.fileDescriptor, Int(st.st_size)) else { return .damaged }
        }
        let asset = FilmDecoding.asset(file, kind: kind, precise: true)
        // On this thread and not in a task: many checks that wait for tasks could take all the threads that tasks run on.
        return play(asset, boxed)
    }
    private static func filmFits(_ fd: Int32, _ size: Int) -> Bool {
        var at = 0, film = false, head = [UInt8](repeating: 0, count: 16)
        while at < size {
            let n = pread(fd, &head, 16, off_t(at))
            if n < 8 { return film && head[0..<max(0, n)].allSatisfy { $0 == 0 } }
            let (length, type) = head.withUnsafeBytes { p -> (Int, String) in
                let b = Bytes(p), l = Int(b.u32(0))
                return (l == 1 ? b.number(8, 8) : l == 0 ? size - at : l, b.tag(4))
            }
            if type == "moov" { film = true }
            guard length >= 8, length <= size - at else { return false }
            at += length
        }
        return film
    }
    private static func play(_ asset: AVURLAsset, _ boxed: Bool) -> Verdict {
        /// Kinds and codecs that the system does not have
        func verdict(_ e: Error?) -> Verdict {
            guard let e = e as? AVError else { return boxed ? .damaged : .unknown }
            return [.fileFormatNotRecognized, .decoderNotFound, .decoderTemporarilyUnavailable, .formatUnsupported, .operationNotSupportedForAsset, .contentIsProtected].contains(e.code) || !boxed ? .unknown : .damaged
        }
        var tracks: [AVAssetTrack] = []
        for type in [AVMediaType.video, .audio] {
            let done = DispatchSemaphore(value: 0), answer = Answer()
            asset.loadTracks(withMediaType: type) { answer.tracks = $0; answer.error = $1; done.signal() }
            done.wait()
            guard let found = answer.tracks else { return verdict(answer.error) }
            tracks += found
        }
        do {
            if tracks.isEmpty { return .unknown }       // only sound is fine too
            // One after another: with all in one reader each has to be read in turn, or it stops.
            for t in tracks {
                let settings: [String: Any]
                switch t.mediaType {
                case .video: settings = [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange]]
                case .audio: settings = [AVFormatIDKey: kAudioFormatLinearPCM]
                default: continue       // times, places and other notes
                }
                let reader = try AVAssetReader(asset: asset), out = AVAssetReaderTrackOutput(track: t, outputSettings: settings)
                out.alwaysCopiesSampleData = false
                guard reader.canAdd(out) else { if t.mediaType == .video { return .unknown }; continue }
                reader.add(out)
                guard reader.startReading() else { return verdict(reader.error) }
                var n = 0
                while autoreleasepool(invoking: { out.copyNextSampleBuffer() != nil }) { n += 1 }
                if reader.status != .completed { return verdict(reader.error) }
                if n == 0 && t.mediaType == .video { return .damaged }
            }
            return .whole
        } catch { return verdict(error) }
    }
}
