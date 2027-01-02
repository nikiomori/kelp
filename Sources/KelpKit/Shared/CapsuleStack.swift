import AppKit
import DesignKit

/// A row of bare icons on the window's grey: the inspector's panel icons, or a pane's new-agent and "+" buttons.
@_spi(Window) public final class CapsuleStack: NSStackView {
    /// The icon of the panel on show, in full ink with a line under it, as the sidebar underlines where you are. The
    /// line moves from one icon to the next (with the `Motion.soft` curve). nil means none is chosen (a pane's
    /// buttons).
    package var chosen: NSView? {
        didSet {
            guard chosen !== oldValue else { return }
            // The pill is a layer of its own. The layer is asked for here, never in layout, because a pane's capsule
            // (nothing chosen) lost its round ends when layout gave it a new layer after rounding the old one.
            wantsLayer = true
            place(moving: oldValue?.superview === self && window != nil)
        }
    }
    /// The line, a layer of its own so it glides.
    let pill = CALayer()
    /// The line's colour: the text's, or the shown profile's in the sidebar's switcher (`ProfileRow`). A new colour
    /// blends in over the line's move.
    package var lineColor = NSColor.labelColor { didSet { paintLine(blending: window != nil) } }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() { paintLine(blending: false) }   // drawing runs in the view's appearance
    private func paintLine(blending: Bool) {
        var color: CGColor?
        effectiveAppearance.performAsCurrentDrawingAppearance { color = lineColor.cgColor }
        let from = pill.presentation()?.backgroundColor ?? pill.backgroundColor
        CATransaction.still { pill.backgroundColor = color }
        guard blending, let from, from != color, !Motion.reduced else { return }
        let blend = CABasicAnimation(keyPath: "backgroundColor")
        blend.fromValue = from
        blend.duration = Motion.base
        blend.timingFunction = Motion.soft
        pill.add(blend, forKey: "blend")
    }
    private func place(moving: Bool) {
        guard let layer, chosen != nil || pill.superlayer != nil else { return }   // a pane's buttons have no pill
        if pill.superlayer !== layer { layer.insertSublayer(pill, at: 0) }
        let frame = chosen.flatMap { $0.superview === self && !$0.isHidden ? line(under: $0.frame) : nil }
        let from = pill.isHidden ? nil : pill.presentation()?.frame ?? pill.frame
        CATransaction.still {
            pill.isHidden = frame == nil
            if let frame, pill.frame != frame {   // a layout during a move lets the move go on
                pill.frame = frame
                pill.cornerRadius = frame.height / 2
            }
        }
        guard moving, let from, let frame, from != frame, !Motion.reduced else { return }
        for (key, old, new) in [
            ("position", NSValue(point: NSPoint(x: from.midX, y: from.midY)), NSValue(point: pill.position)),
            ("bounds", NSValue(rect: NSRect(origin: .zero, size: from.size)), NSValue(rect: pill.bounds))
        ] {
            let move = CABasicAnimation(keyPath: key)
            move.fromValue = old
            move.toValue = new
            move.duration = Motion.base
            move.timingFunction = Motion.soft
            pill.add(move, forKey: key)
        }
    }
    /// The capsule doesn't clip, so a column's count badges can hang past its edge (`PanelIcon` lets them out of the
    /// icon).
    public override var clipsToBounds: Bool {
        get { false }
        set {}
    }
    public override func layout() {
        super.layout()
        place(moving: false)
    }
    /// The line under an icon's frame: about as wide as the glyph, at the frame's foot.
    private func line(under icon: NSRect) -> NSRect {
        let width = Metrics.underline, wide = min(icon.width, Metrics.segmentPoint + 4)
        return NSRect(
            x: icon.midX - wide / 2, y: isFlipped ? icon.maxY - width : icon.minY, width: wide, height: width)
    }
}
