import AppKit
import Core
@preconcurrency import QuickLookThumbnailing   // a request isn't marked Sendable

/// A small picture of a file, as Quick Look draws it: a document's first page, a film's first frame. A tile or a card
/// shows it in place of an icon.
@MainActor
package enum FirstPage {
    /// What was drawn, by the file's path and date and the size asked for: one written again is drawn again.
    private static let kept: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 40
        return cache
    }()

    /// Draws the file at `path` to fit in `size`, in points. Nil when macOS has no picture of it: an icon isn't taken
    /// for one. The drawing stops once the task that asked for it is cancelled.
    package static func picture(of path: String, in size: CGSize) async -> NSImage? {
        // A stat of a file on a slow volume mustn't stall the window.
        let changed = await Task.detached { FileManager.default.modified(path) }.value
        guard let changed, !Task.isCancelled else { return nil }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let key = "\(path)\n\(changed.timeIntervalSince1970) \(size) \(scale)" as NSString
        if let picture = kept.object(forKey: key) { return picture }
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path), size: size, scale: scale, representationTypes: .thumbnail)
        let drawn: NSImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                // Called once whatever happens, for a cancelled request too, and on a queue of Quick Look's.
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { @Sendable picture, _ in
                    done.resume(returning: picture?.nsImage)
                }
            }
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(request)
        }
        if let drawn { kept.setObject(drawn, forKey: key) }
        return drawn
    }
}
