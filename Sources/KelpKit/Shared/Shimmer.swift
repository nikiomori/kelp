import AppKit
import DesignKit

extension NSTextField {
    /// How much of a working name shows between the lights, of the ink it is drawn in (`lit`), so the name is read
    /// wherever the light is. Of a glint's pale copy nothing shows there.
    @_spi(Window) public var shimmerRest: Double { self is GlintLabel ? 0 : InkShade.working(dark: onDark).rest }
    /// How far the light reaches each side of its middle, the same on a short name and a long one. A glint on a light
    /// ground pales the letters under it, so it is narrow: two or three at a time.
    var shimmerReach: CGFloat { onDark ? 30 : 24 }
    private var onDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    /// The light from its middle out: how far, of a reach of 30, and how much of it is left there. Eased, so it
    /// glides over the letters as a reflection would; a straight ramp read as a bar.
    private static let shimmerEdge: [(at: CGFloat, light: CGFloat)] = [(0, 1), (8, 0.75), (18, 0.26), (30, 0)]
    /// How bright a chat's light is when it has said nothing for minutes: dozing, at the same pace.
    static let quietLight: Float = 0.48

    /// Lays a mask over the words that leaves them at `shimmerRest` but for a light, which crosses them at
    /// `Motion.lightPace`, so every working name's light moves alike whatever its length. As one light leaves at the
    /// right, the next comes in at the left, so a glance always finds one: a name whose agent works, in the sidebar
    /// and on its tab. A `quiet` chat's light is fainter. Draw the words in `lit(_:)` for the light to be brighter than
    /// the ink. Under Reduce Motion the light stands still on the left of the name. Off, it takes away only its own
    /// mask, so a name being written in (`SidebarCell.writeIn`) keeps its.
    ///
    /// A `glint` is the same light on a name in blue, which stays whole between the lights: the agent has answered, and
    /// its work still runs. A mask can't brighten letters, so on a dark ground the light is a pale copy of the words
    /// over them. A name being renamed, and any under Reduce Motion, has none.
    @_spi(Window) public func shimmer(_ on: Bool, quiet: Bool = false, glint: Bool = false) {
        let on = on && !(glint && (Motion.reduced || isEditable)), copy = glintCopy
        if on, glint, onDark {
            dropShimmer()
            let copy = copy ?? GlintLabel(labelWithString: "")
            copy.follow(self)
            return copy.shimmer(true)
        }
        copy?.removeFromSuperview()
        guard on else { return dropShimmer() }
        if glint, let mask = layer?.mask, mask.name != Self.shimmerName { return }   // it is being written in
        wantsLayer = true
        guard let layer else { return }
        let mask = (layer.mask?.name == Self.shimmerName ? layer.mask : nil) ?? Self.shimmerMask()
        layer.mask = mask
        guard let lights = mask.sublayers?.first as? CAGradientLayer else { return }
        // The words start past the cell's inset and end where they're cut short.
        let inset: CGFloat = 2, words = max(1, min(attributedStringValue.size().width, bounds.width - 2 * inset))
        let reach = shimmerReach
        let fitted =
            lights.bounds.width == 2 * words && lights.bounds.height == bounds.height
            && mask.value(forKey: "reach") as? CGFloat == reach
        let moving = lights.animation(forKey: "shimmer")
        CATransaction.still {
            mask.frame = layer.bounds
            mask.setValue(quiet, forKey: "quiet")
            mask.setValue(glint, forKey: "glint")
            mask.setValue(reach, forKey: "reach")
            mask.backgroundColor = onDark ? NSColor.black.withAlphaComponent(shimmerRest).cgColor : nil
            lights.opacity = onDark && quiet ? Self.quietLight : 1
            lights.colors = shimmerColors(quiet: quiet)
            guard !fitted else { return }
            // Three lights a name's width apart, on a layer two names wide: moved one name to the right, it looks
            // as it did, so the pass repeats without a seam.
            lights.locations = Self.shimmerStops(words: words, reach: reach).map { NSNumber(value: Double($0)) }
            lights.transform = CATransform3DIdentity   // a frame is set untransformed
            lights.frame = CGRect(x: inset - words, y: 0, width: 2 * words, height: bounds.height)
            // Still, the middle light stands on the name's left third.
            lights.transform = CATransform3DMakeTranslation(Motion.reduced ? words * 0.3 : 0, 0, 0)
        }
        guard !Motion.reduced else { return lights.removeAnimation(forKey: "shimmer") }
        let period = TimeInterval(words / Motion.lightPace)
        guard !fitted || moving?.duration != period else { return }
        let pass = CABasicAnimation(keyPath: "transform.translation.x")
        pass.fromValue = 0
        pass.toValue = words
        pass.duration = period
        pass.repeatCount = .infinity
        pass.beginTime = Motion.beat(period)   // a light rebuilt carries on from where it was
        lights.add(pass, forKey: "shimmer")
    }

    /// Fits the light to the words again after the field changed size (the name was cut shorter or has more room) or
    /// went from a light ground to a dark one.
    @_spi(Window) public func refitShimmer() {
        guard glintCopy == nil else { return shimmer(true, glint: true) }
        guard let mask = layer?.mask, mask.name == Self.shimmerName else { return }
        let said = { mask.value(forKey: $0) as? Bool ?? false }
        shimmer(true, quiet: said("quiet"), glint: said("glint"))
    }

    /// Takes the light's mask away, and leaves another's (a pen's).
    private func dropShimmer() {
        if layer?.mask?.name == Self.shimmerName { layer?.mask = nil }
    }

    /// The pale copy of the words over a name with a glint, on a dark ground.
    var glintCopy: GlintLabel? { subviews.lazy.compactMap { $0 as? GlintLabel }.first }

    /// Where the lights' edges stand on a layer two names wide (0…1), a light at each end and one in the middle.
    /// On a name narrower than two reaches the light is narrowed with it.
    private static func shimmerStops(words: CGFloat, reach: CGFloat) -> [CGFloat] {
        let scale = min(reach, words / 2) / 30 / (2 * words)
        let side = shimmerEdge.dropFirst().map { $0.at * scale }
        return [0, 0.5, 1].flatMap { (middle: CGFloat) -> [CGFloat] in
            (middle > 0 ? side.reversed().map { middle - $0 } : []) + [middle]
                + (middle < 1 ? side.map { middle + $0 } : [])
        }
    }

    /// The mask's ink along the lights, stop by stop. On a dark ground they add to the words' rest behind them; on a
    /// light one they take from full ink, by as much less in a quiet chat, or standing still on the letters.
    private func shimmerColors(quiet: Bool) -> [CGColor] {
        let most = 1 - InkShade.working(dark: false).light
        let depth = CGFloat(quiet || Motion.reduced ? most * Double(Self.quietLight) : most)
        let ink = Self.shimmerEdge.map { edge in
            NSColor.black.withAlphaComponent(onDark ? edge.light : 1 - depth * edge.light).cgColor
        }
        let middle = ink[0], edge = Array(ink.dropFirst())
        return [middle] + edge + edge.reversed() + [middle] + edge + edge.reversed() + [middle]
    }

    /// The ink a working name is drawn in: as light as the text can be on a dark ground and as dark on a light one,
    /// with `color`'s own alpha, so the light has all the room there is. It is chosen anew in each look it is drawn in:
    /// a row or a tab learns of a new look before the name inside it does. The same ink has the same name, so it is
    /// equal to one asked for before.
    @_spi(Window) public func lit(_ color: NSColor) -> NSColor {
        NSColor(name: "lit \(color)") { @Sendable look in
            var rgba: [CGFloat] = [1, 1, 1, 1]
            look.performAsCurrentDrawingAppearance {   // a system colour takes this look
                let srgb = NSColorSpace.sRGB.cgColorSpace.flatMap {
                    color.cgColor.converted(to: $0, intent: .defaultIntent, options: nil)
                }
                if let parts = srgb?.components, parts.count == 4 { rgba = parts }
            }
            let luminance = 0.2126 * rgba[0] + 0.7152 * rgba[1] + 0.0722 * rgba[2]
            return (luminance > 0.5 ? NSColor.white : NSColor.black).withAlphaComponent(rgba[3])
        }
    }

    private static let shimmerName = "shimmer"
    /// The words' rest, and the lights over it (`shimmer` sets both).
    private static func shimmerMask() -> CALayer {
        let mask = CALayer()
        mask.name = shimmerName
        let lights = CAGradientLayer()
        lights.startPoint = CGPoint(x: 0, y: 0.5)
        lights.endPoint = CGPoint(x: 1, y: 0.5)
        mask.addSublayer(lights)
        return mask
    }
}

/// The pale copy of a name's words that shows where its glint is (`NSTextField.shimmer`).
final class GlintLabel: NSTextField {
    /// Lies over `name`'s words, letter on letter.
    func follow(_ name: NSTextField) {
        if superview !== name {
            textColor = .glintBlue
            setAccessibilityElement(false)
            name.wantsLayer = true
            name.addSubview(self)
            wantsLayer = true
            layer?.zPosition = 1   // AppKit draws a label's words in a view of its own, made when it first shows
        }
        if stringValue != name.stringValue { stringValue = name.stringValue }
        if font != name.font { font = name.font }
        lineBreakMode = name.lineBreakMode
        frame = name.bounds
    }
    /// The name under it takes the clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
    /// The light fits the ground, which a label often has only after it is made.
    override package func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refitShimmer()
    }
    override package func layout() {
        super.layout()
        refitShimmer()
    }
}
