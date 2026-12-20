import AppKit

extension NSView {
    /// Shows or hides `part`, a control a row brings in under the pointer, in one movement with what `along` changes:
    /// the row's other parts glide out of its way and back, and `part` fades in where it stands. Shown with the rest
    /// moving, it flew in from where it last was, over them; shown on its own, they jumped. Under Reduce Motion it all
    /// happens at once.
    public func stepAside(showing part: NSView?, _ shown: Bool, along: () -> Void = {}) {
        let coming = shown && part?.isHidden == true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.fast)
            ctx.allowsImplicitAnimation = true
            part?.isHidden = !shown
            along()
            layoutSubtreeIfNeeded()
            guard coming, let part else { return }
            part.wantsLayer = true
            part.layer?.removeAllAnimations()
            guard !Motion.reduced else { return }
            let fade = CABasicAnimation(keyPath: "opacity")   // faint while the rest still moves out of its way
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Motion.fast
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            part.layer?.add(fade, forKey: "fadeIn")
        }
    }
}
