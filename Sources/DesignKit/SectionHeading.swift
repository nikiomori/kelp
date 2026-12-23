import AppKit

/// A section's title over its rows, in a list's section row (`Metrics.rowSection`): 11 semibold, secondary, standing
/// on the row's bottom as Settings' titles do (`sectionHeading()`), so it reads with the rows under it. Only a section
/// that folds has a chevron before it; a count goes after it on its capsule, and `trailing` at the row's end. Every
/// AppKit list draws its headings with this one.
@MainActor
public final class SectionHeading: NSView {
    /// The chevron of a section that folds, which turns as it does (`turn()`).
    public let chevron: NSImageView?
    /// The fold VoiceOver's press does, for a section that folds (a click is the list's own).
    public var onPress: (() -> Void)?
    /// The chevron's width, folded or open, so the title after it doesn't move as the section folds.
    public static let chevronWidth: CGFloat = 10
    /// Where the line starts: the panel's inset, or a palette's edge.
    public var leadingInset: CGFloat {
        get { lead.constant }
        set { lead.constant = newValue }
    }
    /// Where the line ends: the panel's inset after words, a bar's (`Metrics.insetTrailing`) after icon buttons.
    public var trailingInset: CGFloat {
        get { -trail.constant }
        set { trail.constant = -newValue }
    }
    private let label = NSTextField.sectionTitle("")
    private let capsule = CountCapsule()
    private var lead = NSLayoutConstraint(), trail = NSLayoutConstraint()
    private var open: Bool?

    /// The middle of the title's line, which stands low in the row: what the row's plate is centred on.
    var titleMiddle: CGFloat { convert(label.bounds, from: label).midY }

    /// `open` is nil for a section that doesn't fold.
    public init(_ title: String, count: Int? = nil, open: Bool? = nil, trailing: [NSView] = []) {
        chevron = open.map { _ in
            let view = Chevron()
            view.symbolConfiguration = .chrome(Metrics.iconTiny)
            view.contentTintColor = .secondaryLabelColor
            view.widthAnchor.constraint(equalToConstant: SectionHeading.chevronWidth).isActive = true
            return view
        }
        super.init(frame: .zero)
        // The title stands 4 pt over the row's bottom, whatever stands beside it; the line's marks centre on it.
        let line = NSStackView(views: (chevron.map { [$0] } ?? []) + [label, capsule, NSView()] + trailing)
        line.spacing = Metrics.gap
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        lead = line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.inset)
        trail = line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.inset)
        NSLayoutConstraint.activate([
            lead, trail,
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            line.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            line.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
        ])
        if open != nil {
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
        }
        show(title, count: count, open: open)
    }
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Shows another section's title, count and fold, for a list that hands a heading it set aside to another
    /// section. A heading that folds keeps folding.
    public func show(_ title: String, count: Int?, open: Bool?) {
        label.stringValue = title
        capsule.text = count?.formatted() ?? ""
        capsule.isHidden = count == nil
        self.open = open
        (chevron as? Chevron)?.pending = nil
        guard let open else { return }
        chevron?.image = .symbol(open ? "chevron.down" : "chevron.right")
        setAccessibilityLabel(title)
        setAccessibilityHelp(open ? String(localized: "Collapse") : String(localized: "Expand"))
    }

    /// Turns the chevron from where it pointed before the section folded or opened, as a disclosure triangle does: at
    /// once if it is on screen, else once it is (a list's new row).
    public func turn() {
        guard let open else { return }
        (chevron as? Chevron)?.turnOnScreen(from: open ? .pi / 2 : -.pi / 2)
    }

    override public func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        onPress()
        return true
    }
}

/// A heading's chevron, which keeps a turn asked for before it was on screen with a size until it is.
@MainActor
private final class Chevron: NSImageView {
    var pending: CGFloat?
    func turnOnScreen(from angle: CGFloat) {
        pending = angle
        start()
    }
    private func start() {
        guard let angle = pending, window != nil, bounds.width > 0 else { return }
        pending = nil
        turn(from: angle)
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        start()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        start()
    }
}
