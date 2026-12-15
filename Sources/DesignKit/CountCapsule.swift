import AppKit
import SwiftUI

/// A section's count in grey digits after its name, with no plate behind them, as the sidebar puts nothing behind text;
/// the grey keeps a "3" apart from a "+6 −2" beside it. Every list's section shows its count this way (Source Control,
/// Skills & MCP, Databases). VoiceOver reads it as "3 items", because a bare "3" says nothing; text that isn't a number
/// is read as it is.
/// A `badge` is the same a size smaller, on an icon's corner or a segment, in the secondary grey. A count of what
/// failed (`alert`) is in red digits, the only red a count takes. SwiftUI's is `CountCapsuleView`.
public final class CountCapsule: NSView {
    public enum Style: Sendable, CaseIterable {
        /// A section's count: 16 pt, secondary digits.
        case section
        /// A count on a segment: 14 pt, the label's colour.
        case badge
        /// A count on a panel's icon: a badge's digits with no room around them, as nothing is drawn behind them.
        case icon
        var height: CGFloat { self == .section ? Metrics.countCapsule : Metrics.countBadge }
        var digits: NSColor { self == .section ? .tertiaryLabelColor : .secondaryLabelColor }
    }
    /// How a count reads in any capsule: past 99 it's "99+", which keeps the capsule a capsule.
    public static func text(_ count: Int) -> String { count > 99 ? "99+" : "\(count)" }

    private let field = NSTextField(labelWithString: "")
    private let style: Style
    /// Whether the count is of what failed: red digits on a red tint.
    public var alert = false {
        didSet {
            guard alert != oldValue else { return }
            field.textColor = alert ? .textRed : style.digits
            needsDisplay = true
        }
    }
    public var text: String {
        get { field.stringValue }
        set {
            field.stringValue = newValue
            setAccessibilityLabel(Int(newValue).map { String(localized: "\($0) items") } ?? newValue)
        }
    }
    public init(_ style: Style = .section) {
        self.style = style
        super.init(frame: .zero)
        field.font = .uiDigits(TextSize.micro, weight: style == .section ? .regular : .semibold)
        field.textColor = style.digits
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        // The capsule and its edge grow with Text size, as the digits in it do. A single digit stays a circle; on an
        // icon the digits are all there is.
        let edge = style == .icon ? 0 : TextSize.of(Metrics.gapTight)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: edge),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -edge),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: TextSize.of(style.height))
        ])
        if style != .icon { widthAnchor.constraint(greaterThanOrEqualTo: heightAnchor).isActive = true }
        // VoiceOver reads the capsule with its label, not the digits inside it.
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        field.setAccessibilityElement(false)
    }
    public required init?(coder: NSCoder) { fatalError() }
    /// Shows `count`, its digits rolling up when it grew and down when it fell, while the capsule stays in place.
    public func roll(to count: Int) {
        let old = Int(text)
        text = Self.text(count)
        if let old, old != count, !isHiddenOrHasHiddenAncestor { field.roll(up: count > old) }
    }
}

/// `CountCapsule` in SwiftUI: a section's count in grey digits.
public struct CountCapsuleView: View {
    private let count: Int
    public init(_ count: Int) { self.count = count }
    public var body: some View {
        let side = TextSize.of(Metrics.countCapsule)
        Text(CountCapsule.text(count)).font(.ui(TextSize.micro).monospacedDigit())
            .foregroundStyle(.tertiary)
            .padding(.horizontal, TextSize.of(Metrics.gapTight)).frame(minWidth: side, minHeight: side)
            .accessibilityElement(children: .ignore).accessibilityLabel(String(localized: "\(count) items"))
    }
}
