import AppKit
import SwiftUI

/// The states every interactive part shows, in one table, so a button, a chip, a row and a card answer alike:
/// - rest: no plate (an icon button, a row), or `fillRest` (a text button, a chip, a card);
/// - hover: a step past rest, fading in over `Motion.fast` and out over `Motion.hoverOut` (`hoverFade`);
/// - pressed: `fillSelected` at once, a step further on a chosen plate, and a dip while held (`pressDown`);
/// - on: `fillSelected` as its rest, the label in `labelColor`, never the accent (that is for focus and the system's
///   list selection);
/// - disabled: its rest with no plate under the pointer, the label tertiary;
/// - keyboard focus: the system's ring, on the plate's own shape (`drawPlateFocusRingMask`).
/// Nothing moves under Reduce Motion; the fills still change, at once.
extension NSColor {
    /// The plate a control on `rest` shows in a state.
    public static func controlFill(rest: NSColor?, hovering: Bool, pressed: Bool, enabled: Bool = true) -> NSColor? {
        guard enabled else { return rest }
        let fills = pointerFills(past: rest)
        return pressed ? fills.press : hovering ? fills.hover : rest
    }

    /// The colour of a control's glyph or words: secondary at rest, the label's colour when it's on, tertiary when it
    /// can't be used.
    public static func controlLabel(on: Bool, enabled: Bool = true) -> NSColor {
        !enabled ? .tertiaryLabelColor : on ? .labelColor : .secondaryLabelColor
    }
}

@MainActor
extension Motion {
    /// How long a hover plate takes to come (`on`) or to go: what leaves goes faster. 0 under Reduce Motion.
    public static func hoverFade(_ on: Bool) -> TimeInterval { duration(on ? fast : hoverOut) }
}

@MainActor
extension Animation {
    /// A hover plate coming (`on`) or going, in SwiftUI: `.animation(.hover(hovering), value: hovering)`. None under
    /// Reduce Motion.
    public static func hover(_ on: Bool) -> Animation? {
        Motion.reduced ? nil : .easeOut(duration: on ? Motion.fast : Motion.hoverOut)
    }
}

@MainActor
extension NSView {
    /// The focus ring's shape for a control drawn on a plate: the plate's own rounded rect, as its layer's corners
    /// have it, so a capsule's ring is a capsule.
    func drawPlateFocusRingMask() {
        let radius = layer?.cornerRadius ?? 0
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

extension View {
    /// A row's plate in SwiftUI: the chosen grey when `selected`, the hover grey under the pointer, on the row's
    /// continuous corners. The hover fades (`Animation.hover`), and not at all under Reduce Motion.
    public func rowPlate(hovered: Bool, selected: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
                .fill(Color(nsColor: selected ? .fillSelected : hovered ? .fillHover : .clear))
                .animation(.hover(hovered), value: hovered)
        )
    }

    /// A group card in SwiftUI (`GroupCard`): a block of a page on the resting grey, which never answers the pointer.
    public func groupCard(radius: CGFloat = Metrics.radiusMD) -> some View {
        background(Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
