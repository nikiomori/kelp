import AppKit
import DesignKit
import KelpKit

/// A branch or tag on a commit: its name, whether it's drawn stronger (HEAD's branch), and whether it's a remote's
/// branch, which a cloud before the name says.
struct RefLabel: Equatable {
    var text: String, strong = false, remote = false
}

/// A branch's or tag's name in grey words, with no plate, as the sidebar puts nothing behind text: the branch you're
/// on a step darker than the others.
final class Badge: NSView {
    private let text: NSAttributedString
    init(_ label: RefLabel) {
        let color: NSColor = label.strong ? .secondaryLabelColor : .tertiaryLabelColor
        let middle = NSMutableParagraphStyle()
        middle.lineBreakMode = .byTruncatingMiddle   // a branch is cut in the middle, as Finder cuts a name
        let font = NSFont.ui(TextSize.micro, weight: label.strong ? .semibold : .medium)
        // A remote's branch has a cloud before its name, drawn as the pull and push arrows are.
        let words = NSMutableAttributedString(
            attributedString: label.remote
                ? .signed("cloud", nil, size: TextSize.micro, color: color) : NSAttributedString())
        words.append(NSAttributedString(string: (label.remote ? " " : "") + label.text))
        words.addAttributes(
            [.font: font, .foregroundColor: color, .paragraphStyle: middle],
            range: NSRange(location: 0, length: words.length))
        text = words
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.init(300), for: .horizontal)
        toolTip = label.remote ? String(localized: "\(label.text), on the remote") : label.text
    }
    required init?(coder: NSCoder) { fatalError() }
    /// The label grows with Text size, as the words in it do.
    override var intrinsicContentSize: NSSize {
        NSSize(width: min(ceil(text.size().width), 110), height: TextSize.of(16))
    }
    override func draw(_ dirtyRect: NSRect) {
        text.draw(
            with: NSRect(
                x: 0, y: (bounds.height - text.size().height) / 2, width: bounds.width, height: text.size().height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
