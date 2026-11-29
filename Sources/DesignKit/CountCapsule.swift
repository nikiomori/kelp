import AppKit

/// A section's file count on a grey capsule, as in VS Code, because a bare "3" next to "+6 −2" ran into it. Every
/// list's section shows its count this way (Source Control, Skills & MCP, Databases). VoiceOver reads the capsule as
/// "3 items", because a bare "3" says nothing; text that isn't a number is read as it is.
/// A `badge` is the same capsule a size smaller, on an icon's corner or a segment, with digits in the label's colour.
/// A row's own count stays bare digits.
public final class CountCapsule: NSView {
    public enum Style: Sendable, CaseIterable {
        /// A section's count: 16 pt, secondary digits.
        case section
        /// A count on an icon or a segment: 14 pt, the label's colour.
        case badge
        var height: CGFloat { self == .section ? Metrics.countCapsule : Metrics.countBadge }
    }
    /// How a count reads in any capsule: past 99 it's "99+", which keeps the capsule a capsule.
    public static func text(_ count: Int) -> String { count > 99 ? "99+" : "\(count)" }

    private let field = NSTextField(labelWithString: "")
    public var text: String {
        get { field.stringValue }
        set {
            field.stringValue = newValue
            setAccessibilityLabel(Int(newValue).map { String(localized: "\($0) items") } ?? newValue)
        }
    }
    public init(_ style: Style = .section) {
        super.init(frame: .zero)
        field.font = .uiDigits(TextSize.micro, weight: .semibold)
        field.textColor = style == .section ? .secondaryLabelColor : .labelColor
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        // The capsule and its edge grow with Text size, as the digits in it do. A single digit stays a circle.
        let edge = TextSize.of(Metrics.gapTight)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: edge),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -edge),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: TextSize.of(style.height)),
            widthAnchor.constraint(greaterThanOrEqualTo: heightAnchor)
        ])
        // VoiceOver reads the capsule with its label, not the digits inside it.
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        field.setAccessibilityElement(false)
    }
    public required init?(coder: NSCoder) { fatalError() }
    override public var wantsUpdateLayer: Bool { true }
    override public func updateLayer() {
        layer?.backgroundColor = NSColor.fillSelected.cgColor
        layer?.cornerRadius = bounds.height / 2
    }
    override public func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
}
