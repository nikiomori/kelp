import AppKit
import DesignKit

extension NSTextField {
    /// How much of a working name shows between the lights, of the brighter ink it is drawn in (`lit`): about half the
    /// name's own ink, below a quiet name's, so the light is what the eye finds.
    static let shimmerRest = 0.44
    /// How wide one light is: the same on a short name and a long one.
    static let shimmerBand: CGFloat = 36

    /// Lays a mask over the words that leaves them at `shimmerRest` but for a narrow light of full ink, which crosses
    /// them every `period`. As one light leaves at the right, the next comes in at the left, so a glance always finds
    /// one: a name whose agent works, in the sidebar and on its tab. Draw the words in `lit(_:)` for the light to be
    /// brighter than the ink. Under Reduce Motion the light stands still on the left of the name. Off, it takes away
    /// only its own mask, so a name being written in (`SidebarCell.writeIn`) keeps its.
    func shimmer(_ on: Bool, every period: TimeInterval = Motion.shimmer) {
        guard on else {
            if layer?.mask?.name == Self.shimmerName { layer?.mask = nil }
            return
        }
        wantsLayer = true
        guard let layer else { return }
        let mask = (layer.mask?.name == Self.shimmerName ? layer.mask : nil) ?? Self.shimmerMask()
        layer.mask = mask
        guard let lights = mask.sublayers?.first as? CAGradientLayer else { return }
        // The words start past the cell's inset and end where they're cut short.
        let inset: CGFloat = 2, words = max(1, min(attributedStringValue.size().width, bounds.width - 2 * inset))
        let fitted = lights.bounds.width == 2 * words && lights.bounds.height == bounds.height
        let moving = lights.animation(forKey: "shimmer")
        CATransaction.still {
            mask.frame = layer.bounds
            mask.setValue(period, forKey: "period")
            guard !fitted else { return }
            // Three lights a name's width apart, on a layer two names wide: moved one name to the right, it looks
            // as it did, so the pass repeats without a seam.
            let half = min(Self.shimmerBand / 2, words / 2) / (2 * words)
            lights.locations = [0, half, 0.5 - half, 0.5, 0.5 + half, 1 - half, 1].map { NSNumber(value: Double($0)) }
            lights.transform = CATransform3DIdentity   // a frame is set untransformed
            lights.frame = CGRect(x: inset - words, y: 0, width: 2 * words, height: bounds.height)
            // Still, the middle light stands on the name's left third.
            lights.transform = CATransform3DMakeTranslation(Motion.reduced ? words * 0.3 : 0, 0, 0)
        }
        guard !Motion.reduced else { return lights.removeAnimation(forKey: "shimmer") }
        guard !fitted || moving?.duration != period else { return }
        let pass = CABasicAnimation(keyPath: "transform.translation.x")
        pass.fromValue = 0
        pass.toValue = words
        pass.duration = period
        pass.repeatCount = .infinity
        pass.beginTime = Motion.beat(period)   // so every working name's light crosses in step
        lights.add(pass, forKey: "shimmer")
    }

    /// Fits the light to the words again after the field changed size (the name was cut shorter or has more room).
    func refitShimmer() {
        guard let period = layer?.mask?.value(forKey: "period") as? TimeInterval,
            layer?.mask?.name == Self.shimmerName
        else { return }
        shimmer(true, every: period)
    }

    /// The ink a working name is drawn in: as light as the text can be on a dark ground and as dark on a light one,
    /// with `color`'s own alpha, so its light is brighter than the ink around it.
    func lit(_ color: NSColor) -> NSColor {
        var rgba: [CGFloat] = [1, 1, 1, 1]
        effectiveAppearance.performAsCurrentDrawingAppearance {   // a system colour takes this view's look
            let srgb = NSColorSpace.sRGB.cgColorSpace.flatMap {
                color.cgColor.converted(to: $0, intent: .defaultIntent, options: nil)
            }
            if let parts = srgb?.components, parts.count == 4 { rgba = parts }
        }
        let luminance = 0.2126 * rgba[0] + 0.7152 * rgba[1] + 0.0722 * rgba[2]
        return (luminance > 0.5 ? NSColor.white : NSColor.black).withAlphaComponent(rgba[3])
    }

    private static let shimmerName = "shimmer"
    /// The words at `shimmerRest` everywhere, and the lights over them.
    private static func shimmerMask() -> CALayer {
        let mask = CALayer()
        mask.name = shimmerName
        mask.backgroundColor = NSColor.black.withAlphaComponent(shimmerRest).cgColor
        let lights = CAGradientLayer()
        let none = NSColor.clear.cgColor, full = NSColor.black.cgColor
        lights.colors = [full, none, none, full, none, none, full]
        lights.startPoint = CGPoint(x: 0, y: 0.5)
        lights.endPoint = CGPoint(x: 1, y: 0.5)
        mask.addSublayer(lights)
        return mask
    }
}

/// Words a working light runs over while `working` (an agent's step in a page's bar, a chat on a pull request),
/// refitted to the words each time they are laid out. Resting, they are in `ink`.
@MainActor
package final class LitLabel: NSTextField {
    package var working = false {
        didSet {
            guard working != oldValue else { return }
            paint()
            shimmer(working)
        }
    }
    package var ink: NSColor = .secondaryLabelColor {
        didSet { paint() }
    }
    private func paint() { textColor = working ? lit(.labelColor) : ink }
    /// The light's ink is white on a dark ground and black on a light one: taken again in the window's look, since
    /// a label is often made before it has one.
    override package func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }
    override package func layout() {
        super.layout()
        refitShimmer()
    }
}
