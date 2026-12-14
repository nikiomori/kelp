import AppKit
import DesignKit
import KelpKit

/// A branch or tag on a commit: its name, whether it's drawn stronger (HEAD's branch), and what it is, which a glyph
/// before the name says.
struct RefLabel: Equatable {
    /// A local branch, a tag, a remote's branch, or the "+2" that stands for the rest.
    enum Kind { case branch, tag, remote, more }
    var text: String, strong = false, kind = Kind.branch
    var remote: Bool { kind == .remote }
}

/// A branch's or tag's name in the colour of its commit's line (`ink`, a place in the graph's colours), at a strength
/// text can be read in, with no plate, so the name points to its line. A glyph before it says a branch, a tag or a
/// remote's branch; the branch you're on is semibold. The "+2" for the rest is grey.
final class Badge: NSView {
    let text: NSAttributedString
    init(_ label: RefLabel, ink: Int) {
        let color: NSColor = label.kind == .more ? .secondaryLabelColor : GraphView.textColor(ink)
        let middle = NSMutableParagraphStyle()
        middle.lineBreakMode = .byTruncatingMiddle   // a branch is cut in the middle, as Finder cuts a name
        let font = NSFont.ui(TextSize.micro, weight: label.strong ? .semibold : .medium)
        let glyph: String? =
            switch label.kind {
            case .branch: "arrow.triangle.branch"
            case .tag: "tag"
            case .remote: "cloud"
            case .more: nil
            }
        let words = NSMutableAttributedString(
            attributedString: glyph.map { .signed($0, nil, size: TextSize.micro, color: color) } ?? NSAttributedString()
        )
        words.append(NSAttributedString(string: (glyph == nil ? "" : " ") + label.text))
        words.addAttributes(
            [.font: font, .foregroundColor: color, .paragraphStyle: middle],
            range: NSRange(location: 0, length: words.length))
        text = words
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.init(300), for: .horizontal)
        toolTip =
            switch label.kind {
            case .remote: String(localized: "\(label.text), on the remote")
            case .tag: String(localized: "Tag \(label.text)")
            default: label.text
            }
    }
    required init?(coder: NSCoder) { fatalError() }
    /// The label grows with Text size, as the words in it do.
    override var intrinsicContentSize: NSSize {
        NSSize(width: min(ceil(text.size().width), 160), height: TextSize.of(16))
    }
    override func draw(_ dirtyRect: NSRect) {
        text.draw(
            with: NSRect(
                x: 0, y: (bounds.height - text.size().height) / 2, width: bounds.width, height: text.size().height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
