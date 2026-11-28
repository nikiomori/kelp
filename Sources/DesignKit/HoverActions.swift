import AppKit

/// A row's actions that show under the pointer. They keep their room while hidden, so showing or hiding them moves
/// nothing beside them: only their opacity follows the pointer, and while hidden they take no clicks. An action the
/// row doesn't offer at all (a task's ▶ while an agent works on it) is hidden, and gives its room up.
@MainActor
open class HoverActions: NSStackView {
    /// Whether the actions show. They fade in and out, at once off screen or under Reduce Motion.
    public var shown = false {
        didSet {
            guard shown != oldValue else { return }
            let alpha: CGFloat = shown ? 1 : 0
            guard window != nil else { return alphaValue = alpha }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.duration(Motion.fast)
                animator().alphaValue = alpha
            }
        }
    }

    public init(_ views: [NSView] = []) {
        super.init(frame: .zero)
        spacing = Metrics.iconGap
        alphaValue = 0
        views.forEach(addArrangedSubview)
    }
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    override open func hitTest(_ point: NSPoint) -> NSView? { shown ? super.hitTest(point) : nil }
}
