// The address of a page on its plate, in the middle of the bar over it: the site's icon, its name and the page's, and
// the way to read it in another language. While an agent has the page, the plate says so in their place, with the
// button that takes it back, and the page stays where it is.
import AppKit
import DesignKit
import KelpKit

@MainActor
final class PlaceAddress: PointerControl {
    /// Who has the page and what they do there now, with what the user can do about it.
    struct Hold {
        let logo: NSImage?, words: String, tip: String
        /// Whether the words are a step under way, under the light of a working name.
        let acts: Bool
        let take: Choice, second: Choice?
        /// A hand on the button that takes the page.
        let hand: Bool
    }
    struct Choice {
        let title: String, tip: String?, go: () -> Void
    }

    /// As wide as it gets, with the buttons at both sides out of its way, and the least it is squeezed to.
    private static let widest: CGFloat = 440, least: CGFloat = 160
    private let icon = NSImageView(), words = LitLabel(labelWithString: "")
    /// Around the icon: a click opens the site's card (SiteCard.swift). Not while an agent has the page.
    let door = PointerControl()
    private let take = PointerButton(), second = PointerButton()
    private let row = NSStackView(), tools = NSStackView()
    private(set) var address: AddressField?
    private(set) var hold: Hold?
    /// As wide as the site's name, for what the agent does to follow it.
    private var site: NSLayoutConstraint?
    private var isTyped = false

    init() {
        super.init(frame: .zero)
        restFill = .fillRest   // as the search in the window's bar
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        icon.translatesAutoresizingMaskIntoConstraints = false
        door.addSubview(icon)
        door.layer?.cornerRadius = Metrics.radiusSM
        door.setAccessibilityRole(.button)
        door.setAccessibilityLabel(String(localized: "About This Site"))
        words.lineBreakMode = .byTruncatingTail
        words.font = .ui(TextSize.body)
        words.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        words.setContentHuggingPriority(.init(1), for: .horizontal)
        for button in [second, take] {
            button.font = .ui(TextSize.row, weight: .medium)
            button.padding = Metrics.gap
            button.imageHugsTitle = true
            button.restFill = .fillSelected
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        row.spacing = Metrics.gapWide
        row.detachesHiddenViews = true
        row.edgeInsets = NSEdgeInsets(
            top: 0, left: Metrics.gapWide - Metrics.lineGap, bottom: 0, right: Metrics.lineGap)
        row.setClippingResistancePriority(.init(1), for: .horizontal)
        tools.detachesHiddenViews = true
        pin(row)
        let high = TextSize.barCapsule
        NSLayoutConstraint.activate(
            [take, second, door].map { $0.heightAnchor.constraint(equalToConstant: high - 2 * Metrics.lineGap) } + [
                heightAnchor.constraint(equalToConstant: high),
                icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
                icon.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
                icon.centerXAnchor.constraint(equalTo: door.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: door.centerYAnchor),
                door.widthAnchor.constraint(equalToConstant: Metrics.iconSlot + 2 * Metrics.lineGap),
                widthAnchor.constraint(lessThanOrEqualToConstant: Self.widest),
                // Under the window's own size, and the middle before the width: it narrows between the buttons at its
                // sides, and leaves the middle only at its least.
                widthAnchor.constraint(equalToConstant: Self.widest).withPriority(.init(470)),
                widthAnchor.constraint(greaterThanOrEqualToConstant: Self.least).withPriority(.init(480))
            ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Holds it in the middle of `bar`.
    func centre(in bar: NSView) {
        centerXAnchor.constraint(equalTo: bar.centerXAnchor).withPriority(.init(475)).isActive = true
    }

    /// Takes a page's field, after `lead`, with `tools` at the plate's end.
    func hold(_ address: AddressField, after lead: [NSView] = [], tools: [NSView] = []) {
        self.address = address
        address.isPlain = true
        address.onTyping = { [weak self] in self?.typed($0) }
        site = address.widthAnchor.constraint(equalToConstant: 0).withPriority(.init(460))
        address.setContentHuggingPriority(.init(1), for: .horizontal)
        self.tools.setViews(tools, in: .trailing)
        row.setViews(lead + [door, address, words, self.tools, second, take], in: .leading)
        row.setCustomSpacing(Metrics.gapWide - Metrics.lineGap, after: door)   // the icon stands where it stood
        show(hold: nil)
    }
    /// Gives the field back to the page's own bar.
    func giveBack() {
        address?.onTyping = { _ in }
        site?.isActive = false
        address?.removeFromSuperview()
        (address, site) = (nil, nil)
    }

    /// The icon of the page's site, or the glyph of an address that is none.
    func show(icon image: NSImage, warns: Bool, opens: (() -> Void)?) {
        (kept, self.warns, door.onClick) = (image, warns, opens)
        showIcon()
    }
    private var kept: NSImage?, warns = false
    private func showIcon() {
        icon.image = hold.map(\.logo) ?? kept
        icon.contentTintColor = hold == nil && warns ? .systemRed : .secondaryLabelColor
        door.isEnabled = hold == nil && door.onClick != nil
        door.toolTip = door.isEnabled ? door.accessibilityLabel() : nil
    }

    func show(hold: Hold?) {
        self.hold = hold
        showIcon()
        words.stringValue = hold?.words ?? ""
        words.toolTip = hold?.tip
        words.working = hold?.acts == true
        for (button, choice) in [(take, hold?.take), (second, hold?.second)] {
            button.title = choice?.title ?? ""
            button.toolTip = choice?.tip
            button.onClick = choice?.go
        }
        take.image = hold?.hand == true ? .symbol(BrowserTab.takeSymbol, size: Metrics.iconSmall) : nil
        take.imagePosition = take.image == nil ? .noImage : .imageLeading
        fit()
    }

    private func typed(_ on: Bool) {
        isTyped = on
        layer?.borderWidth = on ? Metrics.strokeBold : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.keyboardFocusIndicatorColor.cgColor
        }
        fit()
        if on { superview?.layoutSubtreeIfNeeded() }   // the editor comes where the field is now
    }
    /// While an address is typed it has the whole plate.
    func fit() {
        let says = hold != nil && !isTyped
        words.isHidden = !says
        tools.isHidden = hold != nil
        take.isHidden = !says
        second.isHidden = !says || hold?.second == nil
        if says, let address { site?.constant = address.attributedStringValue.size().width.rounded(.up) + 4 }
        if site?.isActive != says { site?.isActive = says }
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
    /// Beside the field, the plate takes the click for it.
    override func clicked() { address?.selectText(nil) }
}
