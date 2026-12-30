import Agents
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture as an agent takes it: the file itself, or a copy of it. The user's own file stays as it is.
enum PictureCopy {
    /// The longest side of a copy. Models look at pictures smaller than this, and a phone's 48 megapixels as a PNG are
    /// past what agents send.
    static let longest = 4096

    /// The file to give an agent with these `limits` for the picture at `path`. nil when there is no picture in it; the
    /// path in the message is then all it gets, and Kilo doesn't send a message with such a one given.
    static func fit(_ path: String, _ limits: PictureLimits) -> String? {
        let url = URL(fileURLWithPath: path)
        var info = stat()
        // One on a server was made to fit before it was copied there (`HostPasting`).
        guard stat(path, &info) == 0 else { return path }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let kind = CGImageSourceGetType(source).flatMap({ UTType($0 as String) })
        else { return nil }
        guard limits.kinds.contains(kind), info.st_size <= limits.bytes, longestSide(facts(source)) <= limits.side
        else { return make(of: path, within: limits.bytes) }
        // A page's WebP is often saved as a ".png". Codex takes no picture that isn't what its name says.
        let named = UTType(filenameExtension: url.pathExtension)
        if kind == named, limits.takesAnyName || path.allSatisfy(isPlain) { return path }
        return Log.session.attempt("giving a picture another name") {
            let copy = try place(path, kind)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy.path
        } ?? path
    }

    /// Whether every agent finds a file with `sign` in its name.
    private static func isPlain(_ sign: Character) -> Bool {
        sign.isLetter || sign.isNumber || "/._- ".contains(sign)
    }

    /// Writes a copy of the picture at `path`, turned as the photo is and no heavier than `bytes`, and returns where it
    /// is: a PNG when it can be seen through, a JPEG otherwise.
    static func make(of path: String, within bytes: Int = .max) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        // Asked of the file: macOS makes the picture of any HEIC with room for transparency, a phone's photo too.
        let facts = facts(source), isOpaque = facts[kCGImagePropertyHasAlpha] as? Bool != true
        let type = isOpaque ? UTType.jpeg : .png
        for side in sequence(first: min(longest, longestSide(facts)), next: { $0 / 2 }).prefix(while: { $0 > 0 }) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side
            ]
            let data = NSMutableData()
            guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(file, picture, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { return nil }
            guard data.length <= bytes else { continue }
            return Log.session.attempt("copying a picture") {
                let copy = try place(path, type)
                try data.write(to: copy)
                return copy.path
            }
        }
        return nil
    }

    private static func facts(_ source: CGImageSource) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    }
    private static func longestSide(_ facts: [CFString: Any]) -> Int {
        [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].compactMap { facts[$0] as? Int }.max() ?? 0
    }

    /// Where a copy of the file at `path` goes: under its name, without signs, in a folder named as what Kelp saves is,
    /// so the agent isn't told of the copy as the user's own file.
    private static func place(_ path: String, _ kind: UTType) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("kelp-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return folder.appendingPathComponent(String(name.map { isPlain($0) ? $0 : "-" }), conformingTo: kind)
    }
}
