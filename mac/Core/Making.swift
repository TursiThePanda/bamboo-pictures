import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import IOSurface

/// What to make of pictures: another size, another format, or a copy with the edits in it.
struct Making: Sendable, Equatable {
    enum Kind: String, Sendable { case resize, convert, export }
    enum Size: Sendable, Equatable { case same, percent(Double), longest(Int) }
    var kind: Kind
    var encoding = Encoding()       // of a resize only the quality counts, the format stays
    var size = Size.same
    var replace = false             // the original goes to the Trash
    var folder = ""                 // where it is saved; empty = beside the original

    enum Problem: Error { case unreadable, tooLarge, edits, frames, raw, layers, noTrash, changed, disk(String) }
    struct Made: Sendable { var path: String, bin = "", side = "" }        // bin, side: the original and its edits in the Trash

    static let raw = Metadata.raw
    static let largest = 16384

    /// ImageIO writes no WebP and no JPEG XL.
    static func format(_ p: Picture) -> Encoding.Format { .init(kind: p.kind) ?? (["gif", "bmp", "tga", "psd", "ico", "icns"].contains(p.kind) ? .png : .jpeg) }

    /// Blocks its thread.
    func make(_ p: Picture, with reader: ImageReading) throws -> Made {
        let before = Stamp(p.path)
        guard before != nil, let info = try? reader.properties(p.path) else { throw Problem.unreadable }
        func number(_ k: CFString) -> Int { (info[k as String] as? NSNumber)?.intValue ?? 0 }
        var w = number(kCGImagePropertyPixelWidth), h = number(kCGImagePropertyPixelHeight)
        guard w > 0, h > 0 else { throw Problem.unreadable }
        if number(kCGImagePropertyOrientation) >= 5 { swap(&w, &h) }
        guard max(w, h) <= Self.largest else { throw Problem.tooLarge }
        if replace {
            if Self.raw.contains(p.kind) { throw Problem.raw }
            if p.kind == "psd" { throw Problem.layers }
            if number("bamboo.count" as CFString) > 1 { throw Problem.frames }
        }
        let edits: Edits
        do { edits = try Edits.read(p.path) ?? Edits() } catch { throw Problem.edits }

        var e = encoding
        if kind == .resize { e.format = Self.format(p) }
        let profile = info[kCGImagePropertyProfileName as String] as? String ?? ""
        e.srgb = e.srgb || !Self.raw.contains(p.kind) && (profile.isEmpty || profile.localizedCaseInsensitiveContains("sRGB"))
        e.opaque = e.format == .jpeg || number(kCGImagePropertyHasAlpha) == 0
        let deep = e.format != .jpeg && (number(kCGImagePropertyDepth) > 8 || Self.raw.contains(p.kind))

        guard let source = reader.original(p.path, pixels: max(w, h), deep: deep || !edits.look.isPlain) else { throw Problem.unreadable }
        var i = edits.apply(CIImage(cgImage: source))
        let from = i.extent.size, s: Double = switch size {
        case .same: 1
        case .percent(let n): max(0.01, n / 100)
        case .longest(let n): min(1, Double(n) / max(from.width, from.height))
        }
        let to = CGSize(width: max(1, (from.width * s).rounded()), height: max(1, (from.height * s).rounded()))
        guard max(to.width, to.height) <= Double(Self.largest) else { throw Problem.tooLarge }
        let area = CGRect(origin: .zero, size: to)
        if to != from {
            i = i.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: to.height / from.height, kCIInputAspectRatioKey: to.width / from.width * from.height / to.height]).cropped(to: area)
        }
        if e.format == .jpeg { i = i.composited(over: CIImage(color: .white).cropped(to: area)) }
        guard let pixels = IOSurface(properties: [.width: Int(to.width), .height: Int(to.height), .bytesPerElement: deep ? 8 : 4, .pixelFormat: deep ? 0x52476841 : 0x42475241]) else { throw Problem.tooLarge }
        Drawing.context.render(i, to: pixels, bounds: area, colorSpace: e.srgb ? Drawing.srgb : Drawing.p3)

        let fm = FileManager.default, original = URL(fileURLWithPath: p.path)
        let target = folder.isEmpty ? original.deletingLastPathComponent() : URL(fileURLWithPath: folder, isDirectory: true)
        do {
            let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
            defer { try? fm.removeItem(at: temp) }
            let new = temp.appendingPathComponent("new." + e.format.suffix)
            fm.createFile(atPath: new.path, contents: nil)
            guard reader.write(pixels, e, details: p.path, to: new.path) else { throw Problem.unreadable }
            guard Stamp(p.path) == before else { throw Problem.changed }     // somebody else worked on it meanwhile
            let stem = original.deletingPathExtension().lastPathComponent
            // The old ending stays when it already means this format: "a.JPG" and "a.jpeg" do not become "a.jpg".
            let ending = Encoding.Format(kind: p.kind) == e.format ? original.pathExtension : e.format.suffix
            var made = Made(path: "")
            if e.details || replace { Self.copyTimes(original, new, later: replace) }
            if replace {
                Self.copyAttributes(original, new)
                do { (made.bin, made.side) = try Self.trash(p.path) } catch { throw (error as? CocoaError)?.code == .featureUnsupported ? Problem.noTrash : error }
            }
            do { made.path = try Self.place(new, target, stem, ending) } catch {
                if replace { Self.bringBack(made, p.path) }
                throw error
            }
            return made
        } catch let e as Problem { throw e } catch { throw Problem.disk(error.localizedDescription) }
    }

    /// Never over another file: "a.jpg", "a (1).jpg"… Also not where the edits of another picture still lie.
    private static func place(_ new: URL, _ folder: URL, _ stem: String, _ ending: String) throws -> String {
        for n in 0..<10_000 {
            let u = folder.appendingPathComponent(n == 0 ? "\(stem).\(ending)" : "\(stem) (\(n)).\(ending)")
            if FileManager.default.fileExists(atPath: u.path) || FileManager.default.fileExists(atPath: Edits.file(u.path)) { continue }
            do { try FileManager.default.moveItem(at: new, to: u); return u.path } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
    /// The picture and the file with its edits.
    static func trash(_ path: String) throws -> (String, String) {
        var bin: NSURL?, side: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &bin)
        let edits = Edits.file(path)
        if FileManager.default.fileExists(atPath: edits) { try? FileManager.default.trashItem(at: URL(fileURLWithPath: edits), resultingItemURL: &side) }
        return (bin?.path ?? "", side?.path ?? "")
    }
    static func bringBack(_ m: Made, _ path: String) {
        if !m.bin.isEmpty { try? FileManager.default.moveItem(atPath: m.bin, toPath: path) }
        if !m.side.isEmpty { try? FileManager.default.moveItem(atPath: m.side, toPath: Edits.file(path)) }
    }

    /// Turns the picture by a quarter. A mark in the file is enough for most, and nothing is lost by it. Where it cannot be
    /// written, or when the picture has edits already, the turn is one of the edits.
    static func turn(_ p: Picture, clockwise: Bool, with reader: ImageReading) throws {
        var edits: Edits?
        do { edits = try Edits.read(p.path) } catch { throw Problem.edits }
        if edits == nil, ["jpg", "heic", "png", "tiff"].contains(p.kind), try mark(p.path, clockwise: clockwise, with: reader) { return }
        var e = edits ?? Edits()
        e.turn(clockwise: clockwise)
        do { try e.write(p.path) } catch { throw Problem.disk(error.localizedDescription) }
    }
    /// 1, 6, 3 and 8 follow one another clockwise, and so do the mirrored 2, 7, 4 and 5.
    static func turned(_ orientation: Int, clockwise: Bool) -> Int {
        let ring = [2, 7, 4, 5].contains(orientation) ? [2, 7, 4, 5] : [1, 6, 3, 8]
        return ring[((ring.firstIndex(of: orientation) ?? 0) + (clockwise ? 1 : 3)) % 4]
    }
    private static func mark(_ path: String, clockwise: Bool, with reader: ImageReading) throws -> Bool {
        let u = URL(fileURLWithPath: path).resolvingSymlinksInPath(), before = Stamp(u.path), fm = FileManager.default
        guard before != nil, let info = try? reader.properties(u.path) else { throw Problem.unreadable }
        let now = (info[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        do {
            let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true)
            defer { try? fm.removeItem(at: temp) }
            let new = temp.appendingPathComponent(u.lastPathComponent)
            fm.createFile(atPath: new.path, contents: nil)
            guard reader.turn(u.path, orientation: turned(now, clockwise: clockwise), to: new.path) else { return false }
            copyTimes(u, new, later: true)
            copyAttributes(u, new)
            guard Stamp(u.path) == before else { throw Problem.changed }
            _ = try fm.replaceItemAt(u, withItemAt: new, options: .usingNewMetadataOnly)
            return true
        } catch let e as Problem { throw e } catch { throw Problem.disk(error.localizedDescription) }
    }

    /// A picture without a date in it is sorted by the time of its file, so that has to stay. A second later where the file is
    /// another one under the same name, or nobody could tell that it changed.
    private static func copyTimes(_ from: URL, _ to: URL, later: Bool) {
        guard let a = try? FileManager.default.attributesOfItem(atPath: from.path) else { return }
        var b: [FileAttributeKey: Any] = [:]
        if let t = a[.modificationDate] as? Date { b[.modificationDate] = later ? t.addingTimeInterval(1) : t }
        if let t = a[.creationDate] as? Date { b[.creationDate] = t }
        if later, let m = a[.posixPermissions] { b[.posixPermissions] = m }
        try? FileManager.default.setAttributes(b, ofItemAtPath: to.path)
    }
    /// Tags of the Finder, where the file came from and the like.
    private static func copyAttributes(_ from: URL, _ to: URL) {
        let size = listxattr(from.path, nil, 0, 0)
        guard size > 0 else { return }
        var names = [CChar](repeating: 0, count: size)
        guard listxattr(from.path, &names, size, 0) == size else { return }
        for name in names.split(separator: 0).map({ String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }) {
            let n = getxattr(from.path, name, nil, 0, 0, 0)
            guard n >= 0, getxattr(to.path, name, nil, 0, 0, 0) < 0 else { continue }
            var v = [UInt8](repeating: 0, count: n)
            if getxattr(from.path, name, &v, n, 0, 0) == n { setxattr(to.path, name, v, n, 0, 0) }
        }
    }
    /// Tells that a file is still the same one.
    private struct Stamp: Equatable {
        let file: UInt64, size: Int64, seconds: Int, nanos: Int
        init?(_ path: String) {
            var s = stat()
            guard stat(path, &s) == 0 else { return nil }
            file = s.st_ino; size = s.st_size; seconds = s.st_mtimespec.tv_sec; nanos = s.st_mtimespec.tv_nsec
        }
    }
}
extension Edits.Look { var isPlain: Bool { self == Edits.Look() } }
