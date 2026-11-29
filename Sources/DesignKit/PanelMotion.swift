import AppKit

/// How a panel that floats over the window (Quick Open, the ⌃Tab switcher, Quick Entry) comes and goes. Its
/// content fades in, growing from `Motion.comeScale` about its top, over `Motion.appear` on `Motion.soft`; it fades
/// out a little quicker, shrinking to `Motion.goneScale`, and only then leaves the screen. Only the content's layer
/// moves, so the panel takes the keys from its first frame. Under Reduce Motion it shows and goes at once.
@MainActor
extension NSWindow {
    /// The keys of the content layer's animations, coming in and going away.
    public static let comingIn = "comingIn", goingAway = "goingAway"

    /// Whether the panel is on screen and fading away (`floatAway`).
    public var isGoingAway: Bool { isVisible && contentView?.layer?.animation(forKey: Self.goingAway) != nil }

    /// Lets the panel come in. Call it right before ordering the panel front. On screen already, it stays as it is;
    /// fading away, it turns back from wherever the fade had got to.
    public func floatIn() {
        let back = isGoingAway
        guard !isVisible || back, let content = contentView else { return }
        content.wantsLayer = true
        guard let layer = content.layer else { return }
        let now = layer.presentation()
        layer.removeAnimation(forKey: Self.goingAway)   // the model is whole: the fade only showed it going
        guard !Motion.reduced else { return }
        let small = content.aboutTop(CATransform3DMakeScale(Motion.comeScale, Motion.comeScale, 1))
        let come = Self.change(
            opacity: back ? now?.opacity ?? 0 : 0, to: 1, transform: back ? now?.transform ?? small : small,
            to: CATransform3DIdentity)
        come.duration = Motion.appear
        come.timingFunction = Motion.soft
        layer.add(come, forKey: Self.comingIn)
    }

    /// Fades the panel away, then takes it off the screen (and off its parent window). What it was closed for happens
    /// at once, without waiting for this; `floatIn` meanwhile turns it back.
    public func floatAway() {
        guard isVisible, !isGoingAway else { return }
        guard !Motion.reduced, let content = contentView, let layer = content.layer else { return leave() }
        let now = layer.presentation(), fade = UUID().uuidString
        let away = Self.change(
            opacity: now?.opacity ?? 1, to: 0, transform: now?.transform ?? CATransform3DIdentity,
            to: content.aboutTop(CATransform3DMakeScale(Motion.goneScale, Motion.goneScale, 1)))
        away.duration = Motion.fast
        away.timingFunction = CAMediaTimingFunction(name: .easeIn)
        // Gone until it comes again: the panel's last picture stays faded while it's away, so ordering it in never
        // shows it whole for a frame before it comes in (`floatIn` takes this away).
        away.fillMode = .forwards
        away.isRemovedOnCompletion = false
        away.setValue(fade, forKey: "fade")
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs the completion on the main thread
                // Unless it was brought back meanwhile (and maybe sent away again, by another fade).
                guard let self,
                    self.contentView?.layer?.animation(forKey: Self.goingAway)?.value(forKey: "fade") as? String == fade
                else { return }
                self.leave()
            }
        }
        layer.removeAnimation(forKey: Self.comingIn)
        layer.add(away, forKey: Self.goingAway)
        CATransaction.commit()
    }

    private func leave() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }

    private static func change(opacity: Float, to end: Float, transform: CATransform3D, to place: CATransform3D)
        -> CAAnimationGroup
    {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = end
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = NSValue(caTransform3D: transform)
        scale.toValue = NSValue(caTransform3D: place)
        let group = CAAnimationGroup()
        group.animations = [fade, scale]
        return group
    }
}

extension NSView {
    /// `transform` about the middle of the view's top edge, wherever its layer's anchor is.
    func aboutTop(_ transform: CATransform3D) -> CATransform3D {
        let size = bounds.size, anchor = layer?.anchorPoint ?? .zero
        // The layer stands in its superlayer's terms, whose y runs down when the superview is flipped.
        let x = size.width * (0.5 - anchor.x)
        let y = (superview?.isFlipped == true ? 0 : size.height) - anchor.y * size.height
        return CATransform3DConcat(
            CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), transform),
            CATransform3DMakeTranslation(x, y, 0))
    }
}
