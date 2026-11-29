import AppKit

/// A block of a page on the resting grey (a page's group of facts, the start page's card), which never answers the
/// pointer. A page's blocks take `radiusMD`; the start page's card is rounder and edged by a hairline. SwiftUI's is
/// `.groupCard()`. A card that is a field's box (the start page's prompt) is `focused` while its field is, ringed in
/// the focus colour as a field is.
@MainActor
public final class GroupCard: NSView {
    private let radius: CGFloat, hairline: Bool
    public var focused = false { didSet { if focused != oldValue { needsDisplay = true } } }
    public init(radius: CGFloat = Metrics.radiusMD, hairline: Bool = false) {
        self.radius = radius
        self.hairline = hairline
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override public var wantsUpdateLayer: Bool { true }
    override public func updateLayer() {
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = focused ? Metrics.strokeBold : hairline ? Metrics.hairline : 0
        layer?.borderColor = (focused ? NSColor.keyboardFocusIndicatorColor : .separatorColor).cgColor
        layer?.backgroundColor = NSColor.fillRest.cgColor
    }
}

/// A card that is a choice (a task on a board, a page, a template), with the states of every control
/// (`NSColor.controlFill`): the resting grey, a step darker under the pointer, darker still and dipping while held, and
/// the chosen grey when `isSelected`. One that can't be chosen now is faded. With Full Keyboard Access, Tab reaches it,
/// its ring follows its corners, and Space or Return chooses it (`PointerControl`). What it shows is pinned in it.
@MainActor
open class ChoiceCard: PointerControl {
    public var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            restFill = isSelected ? .fillSelected : .fillRest
            setAccessibilitySelected(isSelected)
        }
    }
    override open var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : Metrics.unavailable } }

    override public init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = Metrics.radiusMD
        restFill = .fillRest
        layer?.removeAllAnimations()   // a card that comes in rests on its grey at once, not fading to it
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required public init?(coder: NSCoder) { fatalError() }
}
