import Foundation
import ImageIO
import IOSurface
import CoreGraphics

/// ImageIO work of the service, taken from Bamboo Files. Only the service parses the bytes of pictures.
/// The picture comes as Display P3: every sRGB colour fits, and the wide colours of phones stay.
enum ImageDecoding {
    static let largestDecode = 16384
    static let largestFile = 2 << 30

    /// The file's bytes mapped read-only; the service has a descriptor, not a path.
    static func map(_ file: FileHandle, largest: Int = largestFile) -> Data? {
        var st = stat()
        guard fstat(file.fileDescriptor, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0, st.st_size <= largest else { return nil }
        let size = Int(st.st_size)
        guard let p = mmap(nil, size, PROT_READ, MAP_PRIVATE, file.fileDescriptor, 0), p != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: p, count: size, deallocator: .unmap)
    }

    /// The source and the mapped bytes it reads; keep the Data alive while the source is used.
    static func open(_ file: FileHandle) -> (source: CGImageSource, data: Data)? {
        guard let data = map(file),
              let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return (s, data)
    }

    /// Only property-list types, bounded: the app need not trust the shape of the reply.
    static func plain(_ value: Any, depth: Int = 0, budget: inout Int) -> Any? {
        budget -= 1
        if budget < 0 || depth > 5 { return nil }
        switch value {
        case let s as String: return String(s.prefix(1000))
        case let n as NSNumber: return n
        case let a as [Any]:
            return a.prefix(256).compactMap { plain($0, depth: depth + 1, budget: &budget) }
        case let d as [AnyHashable: Any]:
            var out: [String: Any] = [:]
            for (k, v) in d.prefix(256) {
                guard let key = k as? String, let clean = plain(v, depth: depth + 1, budget: &budget) else { continue }
                out[String(key.prefix(200))] = clean
            }
            return out
        default: return nil
        }
    }

    static func info(_ file: FileHandle) -> Data? {
        guard let opened = open(file) else { return nil }
        let source = opened.source
        guard let type = CGImageSourceGetType(source) as String?,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        var budget = 4000
        guard var clean = plain(props, budget: &budget) as? [String: Any] else { return nil }
        clean["bamboo.type"] = type
        clean["bamboo.count"] = CGImageSourceGetCount(source)
        // The part of a picture for bright screens, which an edited copy does not have.
        clean["bamboo.hdr"] = [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap].contains { CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil }
        withExtendedLifetime(opened.data) {}
        return try? PropertyListSerialization.data(fromPropertyList: clean, format: .binary, options: 0)
    }

    static func decode(_ file: FileHandle, maxPixels: Int, fromImageAlways: Bool, deep: Bool = false) -> (IOSurface, Int, Int)? {
        guard let opened = open(file) else { return nil }
        defer { withExtendedLifetime(opened.data) {} }
        let source = opened.source
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let w = p?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard w <= 1 << 18, h <= 1 << 18, w * h <= 500_000_000 else { return nil }     // only what comes out has to be small: a long panorama is fine
        let longest = max(w, h)
        let cap = min(maxPixels, largestDecode)
        let options: [CFString: Any] = [
            fromImageAlways ? kCGImageSourceCreateThumbnailFromImageAlways : kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest > 0 ? min(longest, cap) : cap,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0, image.width <= largestDecode, image.height <= largestDecode,
              let surface = IOSurface(properties: [
                .width: image.width, .height: image.height, .bytesPerElement: deep ? 8 : 4,
                .pixelFormat: deep ? halves : 0x42475241 /* 'BGRA' */,
              ]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let ctx = CGContext(data: surface.baseAddress, width: image.width, height: image.height,
                                  bitsPerComponent: deep ? 16 : 8, bytesPerRow: surface.bytesPerRow, space: space,
                                  bitmapInfo: deep ? deepInfo(.premultipliedLast) : CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.clear(rect)
        ctx.draw(image, in: rect)
        return (surface, w > 0 ? w : image.width, h > 0 ? h : image.height)
    }

    static let halves: UInt32 = 0x52476841 // 'RGhA'
    static func deepInfo(_ alpha: CGImageAlphaInfo) -> UInt32 { CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue | alpha.rawValue }

    // MARK: Writing

    private static func put(_ data: Data, _ output: FileHandle) -> Bool {
        var st = stat()
        guard data.count > 0, fstat(output.fileDescriptor, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        do { try output.truncate(atOffset: 0); try output.write(contentsOf: data); try output.synchronize(); return true } catch { return false }
    }

    static func turn(_ file: FileHandle, to output: FileHandle, orientation: Int) -> Bool {
        guard (1...8).contains(orientation), let opened = open(file), let type = CGImageSourceGetType(opened.source) as String?,
              ["public.jpeg", "public.heic", "public.heif", "public.png", "public.tiff"].contains(type) else { return false }
        defer { withExtendedLifetime(opened.data) {} }
        // Pages of a TIFF and frames of a PNG would be lost. In a HEIC more images are a gain map or a burst, and the copy keeps them.
        guard type.hasPrefix("public.hei") || CGImageSourceGetCount(opened.source) == 1 else { return false }
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, type as CFString, 1, nil),
              CGImageDestinationCopyImageSource(d, opened.source, [kCGImageDestinationOrientation: orientation] as CFDictionary, nil) else { return false }
        return put(data as Data, output)
    }

    /// Keys of `how`: type, quality, details, place, srgb, opaque.
    static func write(_ pixels: IOSurface, details file: FileHandle, to output: FileHandle, how: [String: Any]) -> Bool {
        let w = pixels.width, h = pixels.height, deep = pixels.bytesPerElement == 8
        guard let type = how["type"] as? String, ["public.jpeg", "public.heic", "public.avif", "public.png", "public.tiff"].contains(type),
              w > 0, h > 0, w <= largestDecode, h <= largestDecode, pixels.pixelFormat == (deep ? halves : 0x42475241), pixels.bytesPerRow >= w * (deep ? 8 : 4),
              pixels.allocationSize >= pixels.bytesPerRow * h, let quality = how["quality"] as? Double, quality.isFinite,
              let space = CGColorSpace(name: how["srgb"] as? Bool == true ? CGColorSpace.sRGB : CGColorSpace.displayP3) else { return false }
        pixels.lock(options: .readOnly, seed: nil)
        defer { pixels.unlock(options: .readOnly, seed: nil) }
        let opaque = how["opaque"] as? Bool ?? true
        let bits = deep ? deepInfo(opaque ? .noneSkipLast : .premultipliedLast) : CGBitmapInfo.byteOrder32Little.rawValue | (opaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue
        guard let provider = CGDataProvider(dataInfo: nil, data: pixels.baseAddress, size: pixels.bytesPerRow * h, releaseData: { _, _, _ in }),
              let image = CGImage(width: w, height: h, bitsPerComponent: deep ? 16 : 8, bitsPerPixel: deep ? 64 : 32, bytesPerRow: pixels.bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: bits),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return false }
        var out: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        if let opened = open(file), var p = CGImageSourceCopyPropertiesAtIndex(opened.source, 0, nil) as? [CFString: Any] {
            if how["details"] as? Bool == true {
                // Only what describes the picture. The rest belongs to the old file or format.
                p = p.filter { [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyExifAuxDictionary].contains($0.key) }
                if var t = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                    t[kCGImagePropertyTIFFOrientation] = 1
                    for k in [kCGImagePropertyTIFFCompression, kCGImagePropertyTIFFPhotometricInterpretation, kCGImagePropertyTIFFTileWidth, kCGImagePropertyTIFFTileLength] { t[k] = nil }
                    p[kCGImagePropertyTIFFDictionary] = t
                }
                if var e = p[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                    for k in [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifColorSpace, kCGImagePropertyExifMakerNote] { e[k] = nil }
                    p[kCGImagePropertyExifDictionary] = e
                }
                if var i = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
                    i[kCGImagePropertyIPTCImageOrientation] = nil
                    if how["place"] as? Bool != true {
                        for k in [kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState, kCGImagePropertyIPTCCountryPrimaryLocationName,
                                  kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCContentLocationName, kCGImagePropertyIPTCContentLocationCode] { i[k] = nil }
                    }
                    p[kCGImagePropertyIPTCDictionary] = i
                }
                out.merge(p) { a, _ in a }
            }
            if how["place"] as? Bool == true, let g = (CGImageSourceCopyPropertiesAtIndex(opened.source, 0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary] { out[kCGImagePropertyGPSDictionary] = g }
            withExtendedLifetime(opened.data) {}
        }
        if !["public.png", "public.tiff"].contains(type) { out[kCGImageDestinationLossyCompressionQuality] = min(1, max(0.05, quality)) }
        if type == "public.tiff" { var t = out[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]; t[kCGImagePropertyTIFFCompression] = 5; out[kCGImagePropertyTIFFDictionary] = t }     // LZW, without a loss
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, image, out as CFDictionary)
        return CGImageDestinationFinalize(d) && put(data as Data, output)
    }
}
