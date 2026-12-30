import AppKit
import IOSurface

/// SVG, which ImageIO does not read. A drawing can name other files and pages of the web, and the system would fetch them.
/// The sandbox of the service has neither files nor network, so such a drawing only comes out without them.
enum DrawingDecoding {
    static let largestFile = 64 << 20
    private static let one = NSLock()       // nobody promises that several may be drawn at once

    private static func open(_ file: FileHandle) -> NSImage? {
        guard let data = ImageDecoding.map(file, largest: largestFile) else { return nil }
        // Asked for only when it looks like one: the system would also open a PDF and more here.
        guard data.prefix(1 << 16).range(of: Data("<svg".utf8)) != nil || data.prefix(1 << 16).range(of: Data(":svg".utf8)) != nil else { return nil }
        guard let i = NSImage(data: Data(data)), i.size.width.isFinite, i.size.height.isFinite, i.size.width > 0, i.size.height > 0, max(i.size.width, i.size.height) <= 262_144 else { return nil }
        return i
    }
    static func size(_ file: FileHandle) -> (Int, Int)? {
        one.lock(); defer { one.unlock() }
        return open(file).map { (max(1, Int($0.size.width.rounded())), max(1, Int($0.size.height.rounded()))) }
    }
    /// The long side gets `maxPixels`, however small the drawing says it is. On white, as a browser shows it: most drawings are dark lines on nothing.
    static func decode(_ file: FileHandle, maxPixels: Int) -> IOSurface? {
        one.lock(); defer { one.unlock() }
        guard let i = open(file) else { return nil }
        let k = Double(min(maxPixels, ImageDecoding.largestDecode)) / max(i.size.width, i.size.height)
        let w = max(1, Int((i.size.width * k).rounded())), h = max(1, Int((i.size.height * k).rounded()))
        guard let s = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .pixelFormat: 0x42475241 /* 'BGRA' */]) else { return nil }
        s.lock(options: [], seed: nil)
        defer { s.unlock(options: [], seed: nil) }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let c = CGContext(data: s.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow, space: space,
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(all)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        i.draw(in: all, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.current = old
        return s
    }
}
