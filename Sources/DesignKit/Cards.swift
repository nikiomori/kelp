import AppKit
import SwiftUI

/// The box of a field drawn by hand (the start page's prompt): an edge and no fill, ringed in the focus colour while
/// its field is `focused`, as a field is.
@MainActor
public final class FieldBox: NSView {
    public var focused = false { didSet { if focused != oldValue { needsDisplay = true } } }
    override public init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override public var wantsUpdateLayer: Bool { true }
    override public func updateLayer() {
        layer?.cornerRadius = Metrics.radiusLG
        layer?.cornerCurve = .continuous
        layer?.borderWidth = focused ? Metrics.strokeBold : Metrics.hairline
        layer?.borderColor = (focused ? NSColor.keyboardFocusIndicatorColor : .separatorColor).cgColor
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

/// `ChoiceCard` in SwiftUI, for a card on its own `ground` (a board's card on the text background): the hover grey over
/// it while `hovered` (the card tracks the pointer, for what it shows then too), the pressed grey and a dip while held,
/// and with Full Keyboard Access a focus ring on its corners. Nothing moves under Reduce Motion.
public struct ChoiceCardStyle: ButtonStyle {
    private let ground: Color, hovered: Bool, radius: CGFloat
    public init(ground: Color, hovered: Bool, radius: CGFloat = Metrics.radiusMD) {
        self.ground = ground
        self.hovered = hovered
        self.radius = radius
    }
    public func makeBody(configuration: Configuration) -> some View {
        Card(configuration: configuration, ground: ground, hovered: hovered, radius: radius)
    }

    private struct Card: View {
        let configuration: Configuration, ground: Color, hovered: Bool, radius: CGFloat
        @Environment(\.isFocused) private var focused
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let pressed = configuration.isPressed
            configuration.label
                .background {
                    shape.fill(ground)
                    shape.fill(Color(nsColor: pressed ? .fillSelected : hovered ? .fillHover : .clear))
                        .animation(pressed ? nil : .hover(hovered), value: hovered)
                }
                .overlay {
                    if focused {
                        shape.stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: Metrics.strokeBold)
                    }
                }
                .contentShape(shape)
                .focusEffectDisabled()   // the ring above follows the corners; the system's is a rectangle here
                .pressDip(pressed)
        }
    }
}
