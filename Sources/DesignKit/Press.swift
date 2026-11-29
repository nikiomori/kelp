import AppKit

/// A press, as every control shows it: held, it dips by `Motion.pressDip` at once and stays dipped; let go, it springs
/// back a little past where it was and settles. Nothing moves under Reduce Motion.
@MainActor
extension NSView {
    /// A click in one go, for a press that has no hold (a key, VoiceOver): the view dips about its centre by
    /// `Motion.pressDip` and springs back, a little past where it was. A held press is `pressDown` and `pressUp`.
    public func pressBounce() {
        guard !Motion.reduced, let layer, bounds.width > 0 else { return }
        let dip = Motion.pressDip(bounds.size)
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = [CATransform3DIdentity, scaled(dip), scaled(1 + (1 - dip) * 0.3), CATransform3DIdentity].map
        {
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
    public func pressDown() {
        guard !Motion.reduced, let layer, bounds.width > 0 else { return }
        let dip = CABasicAnimation(keyPath: "transform")
        dip.fromValue = layer.presentation()?.value(forKeyPath: "transform") as? NSValue
        dip.toValue = NSValue(caTransform3D: scaled(Motion.pressDip(bounds.size)))
        dip.duration = Motion.press * 0.3
        dip.timingFunction = CAMediaTimingFunction(name: .easeOut)
        dip.fillMode = .forwards
        dip.isRemovedOnCompletion = false
        layer.add(dip, forKey: "press")
    }

    /// The press let go, or dragged off: from wherever the dip got to, the view springs back a little past where it
    /// was and settles, as `pressBounce` ends. Nothing happens without a press held.
    public func pressUp() {
        guard let layer, let held = layer.animation(forKey: "press"), !held.isRemovedOnCompletion else { return }
        let now = layer.presentation()?.value(forKeyPath: "transform") as? NSValue ?? NSValue(caTransform3D: scaled(1))
        let past = 1 + (1 - Motion.pressDip(bounds.size)) * 0.3
        let spring = CAKeyframeAnimation(keyPath: "transform")
        spring.values = [now, NSValue(caTransform3D: scaled(past)), NSValue(caTransform3D: CATransform3DIdentity)]
        spring.keyTimes = [0, NSNumber(value: 4.0 / 7), 1]   // `pressBounce`'s last two steps, in their own time
        spring.duration = Motion.press * 0.7
        spring.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeIn)]
        layer.add(spring, forKey: "press")
    }

    private func scaled(_ scale: CGFloat) -> CATransform3D { aboutCentre(CATransform3DMakeScale(scale, scale, 1)) }
}
