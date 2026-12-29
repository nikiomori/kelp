import AppKit
import Core
import DesignKit
import ImageIO
import KelpKit
import UniformTypeIdentifiers

/// The two versions a changed file is between, as git's header for it names them: an image's, or a lock file's.
struct PictureSides: Equatable, Sendable {
    enum Side: Equatable, Sendable {
        case none   // a new file has no old side, a deleted one no new side
        case blob(String)
        case file   // the file as it is now, which git may not hold yet
    }
    var old: Side, new: Side

    init(old: Side, new: Side) { (self.old, self.new) = (old, new) }

    /// `live` says that the diff's new side is the folder itself, not something git keeps. Nil when the file is no
    /// image, or when its contents didn't change (a rename).
    init?(_ diff: FileDiff, live: Bool) {
        guard UTType(filenameExtension: (diff.path as NSString).pathExtension)?.conforms(to: .image) == true else {
            return nil
        }
        self.init(file: diff, live: live)
    }

    /// The same for a file of any kind.
    init?(file diff: FileDiff, live: Bool) {
        let lines = diff.header.split(separator: "\n")
        // A link's blob is a path, not the file's contents.
        guard !lines.contains(where: { $0.hasSuffix(" 120000") }) else { return nil }
        let added = lines.contains { $0.hasPrefix("new file mode") }
        // A file git doesn't track yet has no hashes: Kelp wrote its header.
        guard let index = lines.first(where: { $0.hasPrefix("index ") }) else {
            guard added else { return nil }
            (old, new) = (.none, .file)
            return
        }
        let hashes = (index.split(separator: " ").dropFirst().first ?? "").components(separatedBy: "..")
        guard hashes.count == 2 else { return nil }
        old = added ? .none : .blob(hashes[0])
        new = lines.contains { $0.hasPrefix("deleted file mode") } ? .none : live ? .file : .blob(hashes[1])
    }
}

/// A picture read for the diff: what to draw, its size in pixels, and its file's bytes.
struct DiffPicture: Equatable, Sendable {
    /// Nil once it was let go to save memory; its size stays, so its row keeps its height.
    var image: NSImage?
    let size: CGSize, bytes: Int

    /// The longest side kept in memory. A picture is drawn at most as wide as its pane.
    private static let longest = 3200

    /// Decodes `data` whole, so nothing is left to decode on the main thread as the row is drawn.
    init?(_ data: Data) {
        bytes = data.count
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let wide = facts[kCGImagePropertyPixelWidth] as? Int,
            let high = facts[kCGImagePropertyPixelHeight] as? Int,
            let decoded = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,   // a photo's own turn
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: min(max(wide, high), Self.longest)
                ] as CFDictionary)
        else {
            // An SVG, which ImageIO doesn't read, has a size of its own and is drawn sharp at any.
            guard let drawn = NSImage(data: data), drawn.size.width >= 1, drawn.size.height >= 1 else { return nil }
            (image, size) = (drawn, drawn.size)
            return
        }
        let turned = (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        size = turned ? CGSize(width: high, height: wide) : CGSize(width: wide, height: high)
        image = NSImage(cgImage: decoded, size: size)
    }

    /// Bytes of memory the decoded picture takes.
    var cost: Int { image == nil ? 0 : Int(min(size.width, 3200) * min(size.height, 3200)) * 4 }
    /// "240 × 240 · 45 KB"
    var facts: String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded())) · \(DesignKit.bytes(bytes, file: true))"
    }
}

/// What one side of a picture's row shows, or of the row of a file that is neither text nor a picture.
enum PictureSide: Equatable {
    case none, waiting
    case picture(DiffPicture)
    case file(bytes: Int?)   // no picture; its size is nil when it couldn't be read
    case missing(String)

    var picture: DiffPicture? { if case .picture(let picture) = self { picture } else { nil } }
}

/// The pictures of the diff on screen. One is read when its row comes on screen, and shown until a newer one has come,
/// so a row never blinks empty while an agent works.
@MainActor
struct DiffPictures {
    struct Slot: Hashable {
        let path: String, old: Bool
    }
    struct Entry {
        /// What was read: a blob's hash, or the file's stamp then.
        let key: String
        var shown: PictureSide
    }
    var read: [Slot: Entry] = [:]
    /// What is being read now, so a row made again meanwhile doesn't read it twice.
    var reading: [Slot: String] = [:]
    /// Where each file's divider is, from 0 (all new) to 1 (all old).
    var split: [String: CGFloat] = [:]
    /// The files whose pictures are of the folder itself, followed so a new version shows.
    var followed: Set<String> = []
    /// Slots from the one read longest ago, for `trim`.
    private var order: [Slot] = []

    /// Pictures past this much memory are let go, and read again when their row comes back.
    static let room = 256 << 20

    mutating func keep(_ entry: Entry, in slot: Slot) {
        read[slot] = entry
        order.removeAll { $0 == slot }
        order.append(slot)
        var total = read.values.reduce(0) { $0 + ($1.shown.picture?.cost ?? 0) }
        for old in order.dropLast() where total > Self.room {
            guard var picture = read[old]?.shown.picture, picture.image != nil else { continue }
            total -= picture.cost
            picture.image = nil
            read[old]?.shown = .picture(picture)
        }
    }
}

/// Where a picture row's parts go, in a row of `width`. It is worked out apart from the view, because the table asks a
/// row's height before it makes the row.
struct PicturePlan: Equatable {
    /// Each side's picture, or the room for its words.
    var old: NSRect?, new: NSRect?
    var height: CGFloat = 0
    /// One over the other, with a divider: two pictures of one size, in the one-column layout.
    var overlaid = false
    /// Whether the names stand beside the pictures laid one over the other, or over them when there's no room.
    var namesBeside = false

    static let top = Metrics.inset, line = Metrics.control
    /// The room a side takes that has no picture (yet), only words.
    static let bare: CGFloat = 88
    /// The least room beside a picture that its name and facts fit in.
    static let nameRoom: CGFloat = 160

    init(old left: PictureSide, new right: PictureSide, sideBySide: Bool, width: CGFloat) {
        let inset = Metrics.pageInset
        // A picture is never drawn larger than its own size.
        func fit(_ side: PictureSide, _ room: CGFloat) -> CGSize {
            guard let size = side.picture?.size else { return CGSize(width: max(room, 1), height: Self.bare) }
            let scale = min(1, max(room, 1) / size.width)
            return CGSize(width: (size.width * scale).rounded(), height: max(1, (size.height * scale).rounded()))
        }
        func place(_ size: CGSize, in x: CGFloat, _ room: CGFloat, top: CGFloat) -> NSRect {
            NSRect(x: (x + (room - size.width) / 2).rounded(), y: top, width: size.width, height: size.height)
        }
        let under = Self.top + Self.line + Metrics.gap
        if left == .none || right == .none {
            let size = fit(left == .none ? right : left, width - 2 * inset)
            let rect = place(size, in: 0, width, top: under)
            if left == .none { new = rect } else { old = rect }
            height = rect.maxY + Self.top
        } else if !sideBySide, let one = left.picture?.size, one == right.picture?.size {
            overlaid = true
            let size = fit(left, width - 2 * inset)
            namesBeside = (width - size.width) / 2 >= Self.nameRoom
            let rect = place(size, in: 0, width, top: namesBeside ? Self.top + Metrics.gap : under + Metrics.gap)
            (old, new) = (rect, rect)
            height = rect.maxY + Metrics.gap + Self.top
        } else {
            let half = width / 2, sizes = (fit(left, half - 2 * inset), fit(right, half - 2 * inset))
            old = place(sizes.0, in: 0, half, top: under)
            new = place(sizes.1, in: half, half, top: under)
            height = under + max(sizes.0.height, sizes.1.height) + Self.top
        }
    }
}
