import AppKit
import Core
import DesignKit
import KelpKit
import Markdown

/// The agent that made a pull request (`GitHub.PullRequest.agent`), as its row and its page say it: the agent's logo
/// and name in the line's grey. It stays when no chat works on the pull request any more; those that do are `PRChats`.
@MainActor
enum PRMaker {
    /// The agent's name. Cursor is only "Cursor" here: its pull requests come from its cloud and its app too, not just
    /// from the agent in the terminal that Kelp's catalog names.
    static func name(_ id: String, _ app: AppModel) -> String { id == "cursor" ? "Cursor" : app.catalog.name(id) }

    /// The words for the line under a row's title.
    static func words(_ id: String?, _ app: AppModel) -> NSAttributedString? {
        guard let id else { return nil }
        let side = TextSize.of(TextSize.caption), words = NSMutableAttributedString()
        if let logo = app.catalog.icon(id, size: side, quiet: true) {
            let mark = NSTextAttachment()
            mark.image = logo
            // On the letters' middle: an attachment stands on the baseline otherwise.
            mark.bounds = NSRect(x: 0, y: (NSFont.ui(TextSize.caption).capHeight - side) / 2, width: side, height: side)
            words.append(NSAttributedString(attachment: mark))
            words.append(NSAttributedString(string: "\u{2009}"))   // a thin space: an attachment takes no kern
        }
        words.append(NSAttributedString(string: name(id, app)))
        return words
    }

    /// The same for the line under the title of its page. The logo is drawn once for light and once for dark, and the
    /// page takes the one for how it looks now.
    static func html(_ id: String?, _ app: AppModel) -> String? {
        guard let id else { return nil }
        let name = MarkdownHTML.esc(name(id, app))
        guard let logo = app.catalog.icon(id, size: 13, quiet: true), let light = png(logo, .aqua),
            let dark = png(logo, .darkAqua)
        else { return name }
        return "<picture><source media=\"(prefers-color-scheme: dark)\" srcset=\"\(dark)\">"
            + "<img class=\"logo\" alt=\"\" src=\"\(light)\"></picture> \(name)"
    }

    /// `image` at twice its size as it looks in `look`, as a `data:` address.
    private static func png(_ image: NSImage, _ look: NSAppearance.Name) -> String? {
        let side = Int(image.size.width * 2)
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSAppearance(named: look)?.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep.representation(using: .png, properties: [:]).map {
            "data:image/png;base64," + $0.base64EncodedString()
        }
    }
}
