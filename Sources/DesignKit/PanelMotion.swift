import AppKit

/// How a panel that floats over the window (Quick Open, the ⌃Tab switcher, Quick Entry) comes and goes. The window
/// fades in, its shadow with it, over `Motion.appear` on `Motion.soft`, while its content grows from `Motion.comeScale`
/// about its top; it fades out a little quicker, its content shrinking to `Motion.goneScale`, and only then leaves the
/// screen. The window stays where it is, so the panel takes the keys from its first frame. Under Reduce Motion it shows
/// and goes at once.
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
        let now = layer.presentation()?.transform
        layer.removeAnimation(forKey: Self.goingAway)   // the model is whole: the scale only showed it going
        guard !Motion.reduced else { return alphaValue = 1 }
        let small = content.aboutTop(CATransform3DMakeScale(Motion.comeScale, Motion.comeScale, 1))
        let grow = Self.scale(from: back ? now ?? small : small, to: CATransform3DIdentity)
        grow.duration = Motion.appear
        grow.timingFunction = Motion.soft
        layer.add(grow, forKey: Self.comingIn)
        if !back { alphaValue = 0 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.appear
            context.timingFunction = Motion.soft
            animator().alphaValue = 1
        }
    }

    /// Fades the panel away, then takes it off the screen (and off its parent window). What it was closed for happens
    /// at once, without waiting for this; `floatIn` meanwhile turns it back.
    public func floatAway() {
        guard isVisible, !isGoingAway else { return }
        guard !Motion.reduced, let content = contentView, let layer = content.layer else { return leave() }
        let fade = UUID().uuidString
        let shrink = Self.scale(
            from: layer.presentation()?.transform ?? CATransform3DIdentity,
            to: content.aboutTop(CATransform3DMakeScale(Motion.goneScale, Motion.goneScale, 1)))
        shrink.duration = Motion.fast
        shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
        shrink.fillMode = .forwards   // stays small while it's away; `floatIn` takes it off
        shrink.isRemovedOnCompletion = false
        shrink.setValue(fade, forKey: "fade")
        layer.removeAnimation(forKey: Self.comingIn)
        layer.add(shrink, forKey: Self.goingAway)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.fast
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {   // AppKit ends the group on the main thread
                // Unless it was brought back meanwhile (and maybe sent away again, by another fade).
                guard let self,
                    self.contentView?.layer?.animation(forKey: Self.goingAway)?.value(forKey: "fade") as? String == fade
                else { return }
                self.leave()
            }
        }
    }

    private func leave() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }

    private static func scale(from transform: CATransform3D, to place: CATransform3D) -> CABasicAnimation {
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = NSValue(caTransform3D: transform)
        scale.toValue = NSValue(caTransform3D: place)
        return scale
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
