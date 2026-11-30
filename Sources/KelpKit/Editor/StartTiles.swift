import AppKit
import DesignKit

/// A tile that starts an agent: its icon, its name and how full its plan is (a bar and the share, with the reset in
/// the tooltip), in the tile's middle. The default agent's tile is marked by its shortcut in the corner, its border the
/// same as the others': an accent outline read as a second keyboard focus. It highlights on hover.
@MainActor
final class AgentTile: PointerControl {
    private let name: String
    private let icon: NSView
    private let bar = PlanBar()
    private let amount = NSTextField(labelWithString: " ")
    /// Where a click starts the agent, over the tile's bottom inset while the pointer is on the tile (`offerNewGroup`);
    /// blank otherwise. It takes no line of its own, so a resting tile's icon and name stand in its middle.
    private let caption = NSTextField(labelWithString: " ")
    private var badge: NewGroupBadge?
    /// Whether the badge says a click starts the agent in a new group (⌘ held on the tile).
    private var newGroup = false
    /// What a click and a ⌘-click do, for the tooltip.
    private var actions: String?

    convenience init(image: NSImage?, title: String, key: String?, action: @escaping () -> Void) {
        let icon = NSImageView(image: image ?? NSImage())
        icon.symbolConfiguration = .chrome(Metrics.iconMenu)
        icon.contentTintColor = .secondaryLabelColor   // symbols only; real icons keep their colors
        self.init(icon: icon, title: title, key: key, action: action)
    }

    /// The tile for the remaining agents, showing their first icons side by side.
    convenience init(stack images: [NSImage?], title: String, action: @escaping () -> Void) {
        let icons = NSStackView(views: images.map { NSImageView(image: $0 ?? NSImage()) })
        icons.spacing = Metrics.iconGap
        self.init(icon: icons, title: title, key: nil, action: action)
    }

    private init(icon: NSView, title: String, key: String?, action: @escaping () -> Void) {
        self.icon = icon
        name = title
        super.init(frame: .zero)
        onClick = action
        restFill = .fillRest
        let label = NSTextField(labelWithString: title)
        label.font = .ui(TextSize.row)
        label.lineBreakMode = .byTruncatingTail
        label.alignment = .center
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caption.font = .ui(TextSize.caption)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingTail
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        amount.font = .uiDigits(TextSize.caption)
        amount.textColor = .secondaryLabelColor
        bar.alphaValue = 0
        amount.alphaValue = 0
        let column = NSStackView(views: [icon, label, bar, amount])
        column.detachesHiddenViews = true
        column.orientation = .vertical
        column.spacing = Metrics.gap
        column.setCustomSpacing(Metrics.iconGap, after: bar)
        // In the tile's middle, however tall its row makes it, as far in at the top as at the bottom, where the caption
        // comes over the inset: a caption's line and a gap.
        let edge = ceil(caption.fittingSize.height) + Metrics.gap
        column.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.gapWide, bottom: 0, right: Metrics.gapWide)
        column.setHuggingPriority(.required, for: .vertical)   // its content's height, in the tile's middle
        for part in [column, caption] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
            column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: edge),
            heightAnchor.constraint(equalTo: column.heightAnchor, constant: edge + edge).withPriority(
                NSLayoutConstraint.Priority.defaultLow.rawValue),
            icon.heightAnchor.constraint(equalToConstant: Metrics.iconEmpty),
            label.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor, constant: -2 * Metrics.gapWide),
            caption.centerXAnchor.constraint(equalTo: centerXAnchor),
            caption.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Metrics.gap),
            caption.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Metrics.gapWide)
        ])
        if icon is NSImageView { icon.widthAnchor.constraint(equalToConstant: Metrics.iconEmpty).isActive = true }
        if let key {   // the default agent's shortcut, which marks its tile
            let keyLabel = NSTextField.keyHint(key)
            keyLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(keyLabel)
            NSLayoutConstraint.activate([
                keyLabel.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.gap),
                keyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.gapWide)
            ])
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// While the pointer is on the tile, says under the name that a click starts the agent in this folder, and with ⌘
    /// held, that a click starts it in a new group: the new-group badge fades into the icon's corner and the line
    /// changes. The tooltip and VoiceOver say both all the time.
    func offerNewGroup() {
        let badge = NewGroupBadge(size: Metrics.iconPoint)
        badge.pin(to: icon, side: Metrics.iconEmpty, in: self)
        badge.onShow = { [weak self] in
            self?.newGroup = $0
            self?.showPlace()
        }
        self.badge = badge
        actions = String(localized: "New \(name)") + "\n" + String(localized: "⌘-click: in a new group")
        toolTip = actions
        setAccessibilityHelp(actions)
    }
    /// What the caption says: where a click starts the agent, only while the pointer is on the tile.
    static func place(hovering: Bool, newGroup: Bool) -> String {
        !hovering ? " " : newGroup ? String(localized: "In a new group") : String(localized: "In this folder")
    }
    private func showPlace() {
        let text = badge == nil ? " " : Self.place(hovering: hovering, newGroup: newGroup)
        guard caption.stringValue != text else { return }
        if window != nil { caption.crossfade() }
        caption.stringValue = text
        caption.textColor = newGroup ? .labelColor : .secondaryLabelColor
    }
    override func showPointer(hovering: Bool, pressed: Bool) {
        super.showPointer(hovering: hovering, pressed: pressed)
        badge?.pointed = hovering
        showPlace()
    }

    /// Whether the tile keeps room under the name for a plan. While no agent on show has a plan, the tiles are only as
    /// tall as their names.
    var roomForPlan = true {
        didSet {
            bar.isHidden = !roomForPlan
            amount.isHidden = !roomForPlan
        }
    }

    /// Shows how full the agent's plan is, or nothing for a plan that is unused or not read.
    func show(_ note: AgentNote?) {
        bar.show(note)
        amount.stringValue = note?.amount ?? " "
        amount.textColor = note?.color ?? .secondaryLabelColor
        // A plan read once the page is up fades in rather than popping.
        let shown: CGFloat = note == nil ? 0 : 1
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = window == nil ? 0 : Motion.duration(Motion.fast)
            bar.animator().alphaValue = shown
            amount.animator().alphaValue = shown
        }
        toolTip = [actions, note?.tip].compactMap { $0 }.joined(separator: "\n")
        setAccessibilityLabel([name, note?.text].compactMap { $0 }.joined(separator: ", "))
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = Metrics.radiusXL
        layer?.cornerCurve = .continuous
        layer?.borderWidth = Metrics.hairline
        layer?.borderColor = NSColor.separatorColor.cgColor
    }

}

/// A plan's used share as a thin bar in the plan's colour; a new share grows or shrinks the fill (`Motion.base`).
@MainActor
private final class PlanBar: NSView {
    private var used: Double = 0, color: NSColor = .secondaryLabelColor
    private let fill = CALayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(fill)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { Self.size }
    private static let size = NSSize(width: 56, height: 3)   // a thin bar under the tile's name
    func show(_ note: AgentNote?) {
        used = min(note?.used ?? 0, 1)
        color = note?.color ?? .secondaryLabelColor
        needsDisplay = true
        place(moving: window != nil)
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = bounds.height / 2
        layer?.backgroundColor = NSColor.fillSelected.cgColor   // drawing runs in the view's appearance
        fill.backgroundColor = color.cgColor
    }
    override func layout() {
        super.layout()
        place(moving: false)
    }
    private func place(moving: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)   // a layer of its own would ease these over 0.25 s
        fill.cornerRadius = bounds.height / 2
        fill.anchorPoint = .zero
        fill.position = .zero
        CATransaction.commit()
        fill.animate(
            "bounds", to: NSValue(rect: NSRect(x: 0, y: 0, width: bounds.width * used, height: bounds.height)),
            duration: moving ? Motion.base : 0)
    }
}
