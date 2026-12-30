import AppKit
import DesignKit

/// A line under a page's bar that says something about it, with one button. It has no height while it says nothing.
@MainActor
final class PageLine: NSView {
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    private let label = NSTextField(labelWithString: "")
    private let look: (symbol: String?, said: String?, button: String, tip: String?)
    private let onClick: () -> Void

    /// `said` comes before the words that change.
    init(
        _ symbol: String? = nil, _ said: String? = nil, button: String, tip: String? = nil,
        onClick: @escaping () -> Void
    ) {
        look = (symbol, said, button, tip)
        self.onClick = onClick
        super.init(frame: .zero)
        height.isActive = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// What the line says now, empty while it is away.
    private(set) var words: [String] = []

    func show(_ words: [String]) {
        guard words != self.words else { return }
        self.words = words
        if subviews.isEmpty, !words.isEmpty { build() }
        // Going away it keeps its words, as it closes over them.
        if !words.isEmpty { label.attributedStringValue = Self.text(look.said, words) }
        // Not `reveal`: while the line still opens, its height reads as closed, and it would stay open.
        height.slide(to: words.isEmpty ? 0 : subviews.first?.fittingSize.height ?? 0, in: superview)
    }

    /// `said` in `color`, then each of the words, which stand out.
    static func text(_ said: String?, _ words: [String], color: NSColor = .secondaryLabelColor) -> NSAttributedString {
        let quiet: [NSAttributedString.Key: Any] = [.font: NSFont.ui(TextSize.row), .foregroundColor: color]
        let loud: [NSAttributedString.Key: Any] = [
            .font: NSFont.ui(TextSize.row, weight: .medium), .foregroundColor: NSColor.labelColor
        ]
        let text = NSMutableAttributedString(string: said ?? "", attributes: quiet)
        for word in words {
            if text.length > 0 { text.append(NSAttributedString(string: " · ", attributes: quiet)) }
            text.append(NSAttributedString(string: word, attributes: loud))
        }
        return text
    }

    private func build() {
        let icon = look.symbol.map { NSImageView(image: .symbol($0)) }
        icon?.symbolConfiguration = .chrome()
        icon?.contentTintColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let button = PointerButton(title: look.button, action: onClick)
        button.toolTip = look.tip
        button.padding = Metrics.gap
        button.restFill = .fillRest
        pinBottom(Bar.content([icon, label].compactMap(\.self), [button]))
    }
}
