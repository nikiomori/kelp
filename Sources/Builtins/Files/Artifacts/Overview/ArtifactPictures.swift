import AppKit
import Core
import CryptoKit
import ImageIO
import KelpKit

/// The pictures on Artifacts Overview's cards. `ArtifactShots` draws one page at a time, so the cards on screen wait
/// in a line, first come first drawn, and a card that scrolls away leaves it. Each picture is kept as a PNG in Kelp's
/// home (`artifact-pictures`), named by the page's file, its last change and the appearance, so a page is drawn once
/// per change rather than at every opening. Limit: old pictures stay until the folder is emptied by hand; a page's
/// change leaves its earlier picture behind.
@MainActor
@Observable
final class ArtifactPictures {
    var images: [String: NSImage] = [:]
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let shots = ArtifactShots()
    @ObservationIgnored private var line: [Wanted] = []
    /// The picture being drawn, and those being looked for on the disk, by key.
    @ObservationIgnored private var drawing: String?
    @ObservationIgnored private var reading: Set<String> = []
    @ObservationIgnored private let folder: URL
    /// False once a picture couldn't be written: the pictures are then kept for this run only.
    @ObservationIgnored private var keepsOnDisk = true

    private struct Wanted {
        let key: String, path: String, version: Double, dark: Bool, board: Bool
    }

    init(app: AppModel, folder: URL = Paths.root.appendingPathComponent("artifact-pictures")) {
        self.app = app
        self.folder = folder
    }

    /// What names the picture of `item` in `dark` or light: nil for a page with nothing to show. The number goes up
    /// when pages are drawn another way, so that pictures kept from before aren't shown (2: a canvas is its boards).
    static func key(_ item: ArtifactItem, dark: Bool) -> String? {
        item.preview.map { "\($0)|\(item.modified ?? item.created)|\(dark)|2" }
    }

    func image(_ item: ArtifactItem, dark: Bool) -> NSImage? { Self.key(item, dark: dark).flatMap { images[$0] } }

    /// A card showed: its picture comes from the disk, or is drawn in its turn.
    func want(_ item: ArtifactItem, dark: Bool) {
        guard let key = Self.key(item, dark: dark), let path = item.preview, images[key] == nil, drawing != key,
            !line.contains(where: { $0.key == key })
        else { return }
        line.append(
            Wanted(
                key: key, path: path, version: item.modified ?? item.created, dark: dark,
                board: item.type == Artifacts.Kind.design.rawValue))
        read(key)
    }

    /// A card went off screen before its turn: it leaves the line.
    func unwant(_ item: ArtifactItem, dark: Bool) {
        guard let key = Self.key(item, dark: dark) else { return }
        line.removeAll { $0.key == key }
    }

    /// Looks for the picture on the disk, off the main thread. Its place in the line waits meanwhile, and is given up
    /// when it is found. One found after its card went is kept for the card's next time.
    private func read(_ key: String) {
        guard reading.insert(key).inserted else { return }
        let file = file(key)
        Task {
            let kept = await Task.detached(priority: .userInitiated) { Self.picture(at: file) }.value
            reading.remove(key)
            if let kept {
                images[key] = NSImage(cgImage: kept.image, size: kept.size)
                line.removeAll { $0.key == key }
            }
            drawNext()
        }
    }

    private func drawNext() {
        guard drawing == nil, let at = line.firstIndex(where: { !reading.contains($0.key) }) else { return }
        let next = line.remove(at: at)
        drawing = next.key
        Task {
            if let image = await shots.picture(
                file: next.path, version: next.version, dark: next.dark, board: next.board, app: app)
            {
                images[next.key] = image
                keep(image, as: next.key)
            }
            drawing = nil
            drawNext()
        }
    }

    func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".png")
    }

    private func keep(_ image: NSImage, as key: String) {
        guard keepsOnDisk, let bits = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let file = file(key), size = image.size
        Task {
            do {
                try await Task.detached(priority: .utility) { try Self.write(bits, size: size, to: file) }.value
            } catch {
                keepsOnDisk = false   // a full or locked disk: draw them again next time rather than try each one
            }
        }
    }

    /// The picture kept in `file`, decoded here rather than when it is first drawn, and its size in points.
    nonisolated static func picture(at file: URL) -> (image: CGImage, size: NSSize)? {
        guard let png = FileManager.default.contents(atPath: file.path),
            let source = CGImageSourceCreateWithData(png as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            let size = size(of: source)
        else { return nil }
        return (image, size)
    }

    /// The size in points of the picture kept in `file`, which its first bytes say.
    nonisolated static func size(at file: URL) -> NSSize? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap(size(of:))
    }
    private nonisolated static func size(of source: CGImageSource) -> NSSize? {
        guard let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let wide = facts[kCGImagePropertyPixelWidth] as? Double,
            let tall = facts[kCGImagePropertyPixelHeight] as? Double
        else { return nil }
        let perPoint = ((facts[kCGImagePropertyDPIWidth] as? Double) ?? 72) / 72
        return NSSize(width: wide / perPoint, height: tall / perPoint)
    }

    /// Writes `image` as a PNG that keeps its `size` in points.
    nonisolated static func write(_ image: CGImage, size: NSSize, to file: URL) throws {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = size
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try Paths.ensure(file.deletingLastPathComponent())
        try png.write(to: file, options: .atomic)
    }
}
