// What Kelp shows while it waits for something: the arc an agent turns while it works, so everything that is busy
// moves one way, on the same clock.
import AppKit
import SwiftUI

/// A turning arc: three quarters of a ring in the secondary label colour (or `color`), a turn every `Motion.spin`,
/// started on the beat so it turns in step with every other. Under Reduce Motion it stands still. It answers as the
/// system's spinner does: `startAnimation`, `stopAnimation`, and `isDisplayedWhenStopped`.
@MainActor
public final class Spinner: NSView {
    let ring = CAShapeLayer()
    private let size: CGFloat
    private var turning = false
    /// Whether the arc shows, still, while it doesn't turn. As on the system's spinner, it does.
    public var isDisplayedWhenStopped = true { didSet { update() } }
    public var color = NSColor.secondaryLabelColor { didSet { update() } }

    /// A wait on a page, in a sheet or on a button.
    public static func small() -> Spinner { Spinner(size: Metrics.iconSlot) }
    /// A wait inside a row: in its mark's slot, beside a heading or a switch.
    public static func mini() -> Spinner { Spinner(size: Metrics.mark) }

    public init(size: CGFloat) {
        self.size = size
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        let inset: CGFloat = 1.5   // as the agent's mark's
        ring.fillColor = nil
        ring.lineWidth = 1.5
        ring.lineCap = .round
        ring.strokeEnd = 0.75
        ring.frame = bounds
        ring.path = CGPath(ellipseIn: bounds.insetBy(dx: inset, dy: inset), transform: nil)
        layer?.addSublayer(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        followReduceMotion(#selector(update))
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    override public var intrinsicContentSize: NSSize { NSSize(width: size, height: size) }

    public func startAnimation(_ sender: Any?) {
        turning = true
        update()
    }

    public func stopAnimation(_ sender: Any?) {
        turning = false
        update()
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        update()
    }

    @objc private func update() {
        CATransaction.still {
            ring.frame = CGRect(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2, width: size, height: size)
            ring.isHidden = !turning && !isDisplayedWhenStopped
            effectiveAppearance.performAsCurrentDrawingAppearance {
                ring.strokeColor = color.cgColor
            }
        }
        let on = turning && !Motion.reduced
        guard on != (ring.animation(forKey: "spin") != nil) else { return }
        guard on else { return ring.removeAnimation(forKey: "spin") }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -2 * Double.pi
        spin.duration = Motion.spin
        spin.repeatCount = .infinity
        spin.beginTime = Motion.beat(Motion.spin)
        spin.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)   // as the agent's
        ring.add(spin, forKey: "spin")
    }

    override public func layout() {
        super.layout()
        update()
    }
}

/// The spinner in SwiftUI, turning while it shows.
public struct SpinnerView: NSViewRepresentable {
    private let mini: Bool, color: NSColor
    /// `mini` for a wait inside a row.
    public init(mini: Bool = false, color: NSColor = .secondaryLabelColor) { (self.mini, self.color) = (mini, color) }
    public func makeNSView(context: Context) -> Spinner {
        let spinner = mini ? Spinner.mini() : Spinner.small()
        spinner.color = color
        spinner.startAnimation(nil)
        return spinner
    }
    public func updateNSView(_ spinner: Spinner, context: Context) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: Spinner, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}
