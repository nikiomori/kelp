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
            if coming { part?.fadeInPlace() }
        }
    }

    /// Fades in where it stands, in place of gliding in from where it last was.
    public func fadeInPlace() {
        wantsLayer = true
        layer?.removeAllAnimations()
        guard !Motion.reduced else { return }
        let fade = CABasicAnimation(keyPath: "opacity")   // faint while the rest still moves out of its way
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Motion.fast
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer?.add(fade, forKey: "fadeIn")
    }
}

extension NSStackView {
    /// Puts each of `parts`, which stand in this order, in its place the first time it shows. AppKit takes a stack's
    /// hidden parts out of the window and puts them in again with the rest, so a stack that comes and goes (a row that
    /// scrolls, a tab of a workspace) holds only those it has shown.
    public func place(_ parts: [NSView]) {
        for (index, part) in parts.enumerated() where !part.isHidden && part.superview == nil {
            insertArrangedSubview(part, at: parts[..<index].count { $0.superview != nil })
        }
    }
}
