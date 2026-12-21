import AppKit

/// State shown as light along the inside of an edge (an agent asks, failed, or waits for its command). It is a soft
/// glow inward and a hairline, made by the shadow of a frame drawn just outside and clipped to the rounded bounds.
/// The pane's ring and a tab's are this one view, each at its own corner and spread. Nothing outside the edge is
/// tinted, and clicks go through.
@MainActor
public final class EdgeGlow: NSView {
    private let frameLayer = CAShapeLayer()
    private(set) var color: NSColor?
    private var breathing = false
    private var faint = false
    /// How strong the hairline is (the colour's alpha).
    private let line: CGFloat
    /// The corner radius the glow follows (a tab's capsule changes it as it lays out).
    public var radius: CGFloat {
        didSet {
            layer?.cornerRadius = radius
            needsLayout = true
        }
    }

    /// `spread` is how far the light reaches in, and `strength` its opacity at the edge; `line` is the hairline's
    /// strength and `width` its width. A pane's glow keeps to its edge (a short, weak light and a strong 1.5 pt line),
    /// so the text under it stays as it is.
    public init(radius: CGFloat, spread: CGFloat, strength: Float = 0.6, line: CGFloat = 0.5, width: CGFloat = 1) {
        self.radius = radius
        self.line = line
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        layer?.masksToBounds = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = width
        frameLayer.fillRule = .evenOdd
        frameLayer.shadowOffset = .zero
        frameLayer.shadowRadius = spread
        frameLayer.shadowOpacity = strength
        layer?.addSublayer(frameLayer)
        followReduceMotion(#selector(motionChanged))
        // A pane's ring lights a screenful, so with nobody at the window it holds still.
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(motionChanged), name: name, object: nil)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A pane's ring.
    public static func pane() -> EdgeGlow {
        EdgeGlow(radius: Metrics.radiusSM, spread: 6, strength: 0.35, line: 0.9, width: 1.5)
    }

    override public func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows a colour, or none for nil. It fades in and out, and eases into and out of breathing, rather than
    /// switching at once. `faint` gives half the light, for what's there to notice and not to answer.
    public func show(_ color: NSColor?, breathing: Bool, faint: Bool = false) {
        // Every tab's every refresh comes here.
        guard color != self.color || breathing != self.breathing || faint != self.faint else { return }
        self.color = color
        self.breathing = breathing
        self.faint = faint
        guard let color else {
            // The glow keeps its colour and breathing while it fades, and is hidden at the end unless it was called
            // back meanwhile.
            NSAnimationContext.runAnimationGroup({
                $0.duration = Motion.duration(Motion.disappear)
                animator().alphaValue = 0
            }) { [weak self] in
                MainActor.assumeIsolated {   // AppKit runs the completion on the main thread
                    guard let self, self.color == nil else { return }
                    self.isHidden = true
                    self.frameLayer.removeAllAnimations()
                }
            }
            return
        }
        if isHidden {
            alphaValue = 0
            isHidden = false
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.appear)
            ctx.allowsImplicitAnimation = true
            animator().alphaValue = 1
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let light = color.withAlphaComponent(faint ? 0.5 : 1).cgColor
                // The hairline is twice as strong with Increase Contrast, as the grey fills are.
                let edge = min(
                    1, NSColor.fillAlpha(faint ? self.line / 2 : self.line, highContrast: NSColor.increaseContrast))
                layer?.borderColor = color.withAlphaComponent(edge).cgColor
                frameLayer.fillColor = light
                frameLayer.shadowColor = light
            }
        }
        breathe(breathes)
    }

    private var breathes: Bool { color != nil && breathing && !Motion.reduced && NSApplication.shared.isActive }
    @objc private func motionChanged() { breathe(breathes) }

    private func breathe(_ on: Bool) {
        let breathingNow = frameLayer.animation(forKey: "breathe") != nil
        guard on != breathingNow else { return }
        let opacity = frameLayer.presentation()?.opacity ?? 1
        frameLayer.removeAnimation(forKey: "breathe")
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = opacity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        if on {
            animation.fromValue = 1
            animation.toValue = 0.35
            animation.duration = Motion.breathe
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.beginTime = Motion.beat(2 * animation.duration)
            // No faster than it shows.
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            frameLayer.add(animation, forKey: "breathe")
        } else {
            animation.toValue = 1   // back to full from wherever the breath was
            animation.duration = Motion.appear
            frameLayer.add(animation, forKey: "settle")
        }
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let color, !isHidden {
            self.color = nil   // so the same colour is resolved anew
            show(color, breathing: breathing, faint: faint)
        }
    }

    override public func layout() {
        super.layout()
        // Given as the shadow's path, the shadow isn't worked out from the layer's pixels offscreen on every frame of
        // the breathing animation.
        guard bounds.width > 0, bounds.height > 0 else { return }
        let path = Self.frame(around: bounds, radius: min(radius, bounds.height / 2, bounds.width / 2))
        CATransaction.still {
            frameLayer.frame = bounds
            frameLayer.path = path
            frameLayer.shadowPath = path
        }
    }

    /// A band just outside `rect`. Its rounded inner edge is wound against the outer one (mirrored), so the hole stays
    /// a hole under the non-zero rule a shadow path is filled with.
    static func frame(around rect: CGRect, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(rect.insetBy(dx: -40, dy: -40))
        let mirror = CGAffineTransform(translationX: 2 * rect.midX, y: 0).scaledBy(x: -1, y: 1)
        path.addPath(
            CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil), transform: mirror)
        return path
    }
}
