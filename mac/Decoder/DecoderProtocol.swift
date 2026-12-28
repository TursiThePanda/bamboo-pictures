import Foundation
import IOSurface

/// What the app may ask the sandboxed decoder, a cut of the service in Bamboo Files. A file comes as an open
/// descriptor; the service has no path and cannot open anything itself.
@objc protocol DecoderProtocol {
    /// ImageIO's properties of the first picture as a bounded binary property list. nil: not a picture.
    func imageInfo(of file: FileHandle, reply: @escaping (Data?) -> Void)
    /// The first picture upright, at most `maxPixels` on its long side, as a BGRA Display P3 surface.
    func decodeImage(of file: FileHandle, maxPixels: Int, reply: @escaping (IOSurface?) -> Void)
    /// Whether the sandbox refuses to open `probe`, a file the app can read. For the test.
    func sandboxed(_ probe: String, reply: @escaping (Bool) -> Void)
}
