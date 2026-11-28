import AppKit
import DesignKit

/// Quick Open coming and going: its glass fades in, growing from `Motion.comeScale` about its top (under the Search
/// pill), and fades out a little quicker, shrinking to `Motion.goneScale`. Only the content's layer moves, so the panel
/// is key from its first frame. Under Reduce Motion it shows and goes at once.
extension QuickOpen {
    static let coming = "coming", going = "going"

    /// Lets the panel, about to go on screen, come in. `back`: it was fading out, so it comes back from there.
    func appear(back: Bool) {
        guard let content = panel.contentView else { return }
        content.wantsLayer = true
        guard let layer = content.layer else { return }
        let now = layer.presentation()
        layer.removeAnimation(forKey: Self.going)   // the model is whole: the fade only showed it going
        guard !Motion.reduced else { return }
        let small = Self.aboutTop(content, CATransform3DMakeScale(Motion.comeScale, Motion.comeScale, 1))
        let come = Self.change(
            opacity: back ? now?.opacity ?? 0 : 0, to: 1, transform: back ? now?.transform ?? small : small,
            to: CATransform3DIdentity)
        come.duration = Motion.appear
        come.timingFunction = Motion.soft
        layer.add(come, forKey: Self.coming)
    }

    /// Fades the panel away, a little quicker than it came, then orders it out. What was chosen happens at once,
    /// without waiting for this; opening the panel again meanwhile turns it back (`present`).
    func hide() {
        guard panel.isVisible, hiding == nil else { return }
        guard !Motion.reduced, let content = panel.contentView, let layer = content.layer else {
            return panel.orderOut(nil)
        }
        let fade = UUID(), now = layer.presentation()
        hiding = fade
        let away = Self.change(
            opacity: now?.opacity ?? 1, to: 0, transform: now?.transform ?? CATransform3DIdentity,
            to: Self.aboutTop(content, CATransform3DMakeScale(Motion.goneScale, Motion.goneScale, 1)))
        away.duration = Motion.fast
        away.timingFunction = CAMediaTimingFunction(name: .easeIn)
        // Gone until it comes again: the panel's last picture stays faded while it's away, so ordering it in never
        // shows it whole for a frame before it comes in (`appear` takes this away).
        away.fillMode = .forwards
        away.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs the completion on the main thread
                guard let self, self.hiding == fade else { return }   // unless it was opened again meanwhile
                self.hiding = nil
                self.panel.orderOut(nil)
            }
        }
        layer.removeAnimation(forKey: Self.coming)
        layer.add(away, forKey: Self.going)
        CATransaction.commit()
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

    /// `transform` about the middle of the view's top edge, wherever its layer's anchor is.
    static func aboutTop(_ view: NSView, _ transform: CATransform3D) -> CATransform3D {
        let size = view.bounds.size, anchor = view.layer?.anchorPoint ?? .zero
        // The layer stands in its superlayer's terms, whose y runs down when the superview is flipped.
        let x = size.width * (0.5 - anchor.x)
        let y = (view.superview?.isFlipped == true ? 0 : size.height) - anchor.y * size.height
        return CATransform3DConcat(
            CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), transform),
            CATransform3DMakeTranslation(x, y, 0))
    }
}
