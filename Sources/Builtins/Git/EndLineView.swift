// A line of words in a commit's row for the end of a cut line: an arrow in the line's colour and a link.
import AppKit
import DesignKit
import KelpKit

/// "↓ started from Add the product list": the arrow the line's way, the words a link to the commit they name, and
/// "+2" when more lines come to this commit. Words that lead nowhere yet (the commit isn't loaded) are plain.
final class EndLineView: NSStackView {
    init(_ line: EndLine, onClick: @escaping (NSView) -> Void) {
        super.init(frame: .zero)
        spacing = Metrics.gapTight
        alignment = .centerY
        let arrow = NSImageView(image: .symbol(line.down ? "arrow.down" : "arrow.up"))
        arrow.symbolConfiguration = .chrome(Metrics.iconTiny)
        arrow.contentTintColor = GraphView.color(line.ink)
        arrow.setContentCompressionResistancePriority(.required, for: .horizontal)
        addArrangedSubview(arrow)
        guard line.leads else {
            let words = NSTextField.label(line.text, font: .ui(TextSize.micro), color: .secondaryLabelColor)
            words.lineBreakMode = .byTruncatingTail
            words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addArrangedSubview(words)
            return
        }
        addArrangedSubview(link(line.text, tip: line.tip, gives: true, onClick))
        if line.more > 0 { addArrangedSubview(link("+\(line.more)", tip: line.tip, gives: false, onClick)) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A grey link. The words give way when the row is narrow (`gives`); the count keeps its room.
    private func link(_ title: String, tip: String?, gives: Bool, _ onClick: @escaping (NSView) -> Void) -> NSView {
        let link = EndLink(title: title, action: {})
        link.onClick = { [weak link] in if let link { onClick(link) } }
        link.font = .ui(TextSize.micro)
        link.contentTintColor = .secondaryLabelColor
        link.underlinesOnHover = true
        link.toolTip = tip
        link.setContentCompressionResistancePriority(gives ? .defaultLow : .required, for: .horizontal)
        return link
    }
}

/// A link in a list's row, with a hand over it: the row around it is a click target too, and does something else.
final class EndLink: PointerButton {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    /// Words with a format of their own don't take the button's line break, and a link formats its words.
    override var attributedTitle: NSAttributedString {
        get { super.attributedTitle }
        set {
            let words = NSMutableAttributedString(attributedString: newValue), style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            words.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: words.length))
            super.attributedTitle = words
        }
    }
}
