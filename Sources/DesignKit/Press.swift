import AppKit

/// A press, as every control shows it: held, it dips by `Motion.pressDip` at once and stays dipped; let go, it springs
/// back a little past where it was and settles. Nothing moves under Reduce Motion.
@MainActor
extension NSView {
    /// A click in one go, for a press that has no hold (a key, VoiceOver): the view dips about its centre by
    /// `Motion.pressDip` and springs back, a little past where it was. A held press is `pressDown` and `pressUp`.
    /// `part`, in the view's own coordinates, is what's pressed when it's less than the whole view (a segment): the
    /// view dips about its centre, by what that part dips.
    public func pressBounce(part: NSRect? = nil) {
        guard !Motion.reduced, let layer, bounds.width > 0 else { return }
        let part = part ?? bounds
        let dip = Motion.pressDip(part.size)
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = [
            CATransform3DIdentity, scaled(dip, part), scaled(1 + (1 - dip) * 0.3, part), CATransform3DIdentity
        ].map {
            NSValue(caTransform3D: $0)
        }
        animation.keyTimes = [0, 0.3, 0.7, 1]
        animation.duration = Motion.press
        animation.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
            CAMediaTimingFunction(name: .easeIn)
        ]
        layer.add(animation, forKey: "press")
    }

    /// The pointer went down on the view: it dips by `Motion.pressDip` at once, as `pressBounce` starts, and stays
    /// dipped while it's held.
    public func pressDown(part: NSRect? = nil) {
        guard !Motion.reduced, let layer, bounds.width > 0 else { return }
        let part = part ?? bounds
        let dip = CABasicAnimation(keyPath: "transform")
        dip.fromValue = layer.presentation()?.value(forKeyPath: "transform") as? NSValue
        dip.toValue = NSValue(caTransform3D: scaled(Motion.pressDip(part.size), part))
        dip.duration = Motion.press * 0.3
        dip.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dip.fillMode = .forwards
        dip.isRemovedOnCompletion = false
        layer.add(dip, forKey: "press")
    }

    /// The press let go, or dragged off: from wherever the dip got to, the view springs back a little past where it
    /// was and settles, as `pressBounce` ends. Nothing happens without a press held.
    public func pressUp(part: NSRect? = nil) {
        guard let layer, let held = layer.animation(forKey: "press"), !held.isRemovedOnCompletion else { return }
        let part = part ?? bounds
        let now =
            layer.presentation()?.value(forKeyPath: "transform") as? NSValue
            ?? NSValue(caTransform3D: CATransform3DIdentity)
        let past = 1 + (1 - Motion.pressDip(part.size)) * 0.3
        let spring = CAKeyframeAnimation(keyPath: "transform")
        spring.values = [now, NSValue(caTransform3D: scaled(past, part)), NSValue(caTransform3D: CATransform3DIdentity)]
        spring.keyTimes = [0, NSNumber(value: 4.0 / 7), 1]   // `pressBounce`'s last two steps, in their own time
        spring.duration = Motion.press * 0.7
        spring.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeIn)]
        layer.add(spring, forKey: "press")
    }

    /// What was just copied answers once: `rects`, in the view's own coordinates (a terminal's selected rows), light
    /// up in the pressed fill and go out over `Motion.disappear`, as a glow does. Nothing under Reduce Motion.
    public func flash(_ rects: [NSRect]) {
        guard !Motion.reduced, !rects.isEmpty else { return }
        let light = PassThrough(frame: bounds)
        light.wantsLayer = true
        light.layer?.masksToBounds = true   // a selection's rows past the view's edge light nothing outside it
        var fill: CGColor?
        effectiveAppearance.performAsCurrentDrawingAppearance { fill = NSColor.fillPressed.cgColor }
        for rect in rects {
            let part = CALayer()
            part.frame = rect
            part.backgroundColor = fill
            light.layer?.addSublayer(part)
        }
        addSubview(light)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.disappear
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            light.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { light.removeFromSuperview() }   // AppKit ends the group on the main thread
        }
    }

    /// A scale about `part`'s centre, in the view's own coordinates.
    private func scaled(_ scale: CGFloat, _ part: NSRect) -> CATransform3D {
        CATransform3DConcat(
            CATransform3DConcat(
                CATransform3DMakeTranslation(-part.midX, -part.midY, 0), CATransform3DMakeScale(scale, scale, 1)),
            CATransform3DMakeTranslation(part.midX, part.midY, 0))
    }
}

/// A view drawn over others that lets the pointer through to them.
private final class PassThrough: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
