import Foundation
import IOSurface

/// What the app may ask the sandboxed decoder, a cut of the service in Bamboo Files. A file comes as an open
/// descriptor; the service has no path and cannot open anything itself.
@objc protocol DecoderProtocol {
    /// ImageIO's properties of the first picture as a bounded binary property list. nil: not a picture.
    func imageInfo(of file: FileHandle, reply: @escaping (Data?) -> Void)
    /// The first picture upright, at most `maxPixels` on its long side, as a BGRA Display P3 surface.
    func decodeImage(of file: FileHandle, maxPixels: Int, reply: @escaping (IOSurface?) -> Void)
    /// The same with 16 bits for each colour, for saving without a loss.
    func decodeDeep(of file: FileHandle, maxPixels: Int, reply: @escaping (IOSurface?) -> Void)
    /// Copies the picture with another orientation mark into `output`. The picture data stay as they are.
    func turnImage(of file: FileHandle, to output: FileHandle, orientation: Int, reply: @escaping (Bool) -> Void)
    /// Encodes `pixels` into `output` with the details of the picture in `file`. `how` is a property list, see ImageDecoding.write.
    func writeImage(_ pixels: IOSurface, detailsOf file: FileHandle, to output: FileHandle, how: [String: Any], reply: @escaping (Bool) -> Void)
    /// Goes through all data of a picture or a video and tells one of FileCheck.Verdict. Ends after `limit` seconds.
    func checkFile(_ file: FileHandle, kind: String, limit: Double, reply: @escaping (String?) -> Void)
    /// See FilmDecoding.info. nil: not a video.
    func filmInfo(of file: FileHandle, kind: String, reply: @escaping (Data?) -> Void)
    /// One frame of a video, upright, as decodeImage gives a picture.
    func filmFrame(of file: FileHandle, kind: String, maxPixels: Int, reply: @escaping (IOSurface?) -> Void)
    /// Whether the sandbox refuses to open `probe`, a file the app can read. For the test.
    func sandboxed(_ probe: String, reply: @escaping (Bool) -> Void)
}
