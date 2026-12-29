import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A copy of a picture in a format every agent reads: PNG when it can be seen through, JPEG otherwise.
enum PictureCopy {
    /// The longest side of a copy. Models look at pictures smaller than this, and a phone's 48 megapixels as a PNG are
    /// past what agents send.
    static let longest = 4096

    /// Writes a copy of the picture at `path`, turned as the photo is, and returns where it is. nil when the file can't
    /// be read as a picture; its path in the message is then all the agent gets.
    static func make(of path: String) -> String? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest
        ]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        // Asked of the file: macOS makes the picture of any HEIC with room for transparency, a phone's photo too.
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let isOpaque = facts?[kCGImagePropertyHasAlpha] as? Bool != true, type = isOpaque ? UTType.jpeg : .png
        // Named as what Kelp saves is, so the agent isn't told of the copy as the user's own file.
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("kelp-\(UUID().uuidString.prefix(8)).\(isOpaque ? "jpg" : "png")")
        guard let file = CGImageDestinationCreateWithURL(copy as CFURL, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(file, picture, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(file) ? copy.path : nil
    }
}
