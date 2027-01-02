import AppKit
import DesignKit

/// How a row in the sidebar, a tab and the window bar mark the same things.
@MainActor
@_spi(Window) public enum RowMarks {
    /// How much of a paused agent's grey logo shows: about as much as of its name (`InkShade.dim`).
    package static let pausedLogo: CGFloat = 0.8

    /// The tooltip's line for a ⌘-click on the PR and CI marks.
    @_spi(Window) public static var onGitHub: String { String(localized: "⌘-click: open on \("GitHub")") }

    /// The grey changes dot, `Dot`'s size drawn in the badge's title, two dots 2 pt apart when another folder changes
    /// the same files. That is a state to see, not a call to answer, so its form tells it, not orange. It is drawn
    /// (`circle.fill`), not a typed "•", so it is round and the same size in every look's typeface. The window bar's
    /// branch shows it too. One string per kind is kept while the font stays, so a row that redraws with no change
    /// doesn't take a new title.
    package static func dot(shared: Bool) -> NSAttributedString {
        let font = NSFont.ui(TextSize.row, weight: .semibold)
        if let made = madeDots[shared], made.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == font {
            return made
        }
        let size = TextSize.of(Metrics.dot), text = NSMutableAttributedString()
        for _ in 0..<(shared ? 2 : 1) {
            let dot = NSTextAttachment()
            dot.image = NSImage.symbol("circle.fill").withSymbolConfiguration(
                .init(pointSize: Metrics.iconTiny, weight: Metrics.iconWeight))
            // On the letters' middle: an attachment stands on the baseline otherwise.
            dot.bounds = NSRect(x: 0, y: (font.capHeight - size) / 2, width: size, height: size)
            text.append(NSAttributedString(attachment: dot))
        }
        if shared { text.addAttribute(.kern, value: Metrics.iconGap, range: NSRange(location: 0, length: 1)) }
        text.addAttributes(
            [.font: font, .foregroundColor: NSColor.secondaryLabelColor],
            range: NSRange(location: 0, length: text.length))
        madeDots[shared] = text
        return text
    }
    private static var madeDots: [Bool: NSAttributedString] = [:]
}
