import AppKit

extension NSLayoutConstraint {
    /// Returns the constraint at `priority`, for a list of them in `activate`.
    public func withPriority(_ priority: Float) -> NSLayoutConstraint {
        self.priority = .init(priority)
        return self
    }
}

extension NSView {
    /// Adds `v` filling this view, `inset` in from its edges.
    public func pin(_ view: NSView, inset: NSEdgeInsets = NSEdgeInsetsZero) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor, constant: inset.top),
            view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset.bottom),
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset.left),
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset.right)
        ])
    }
}

/// A scroll view's document that starts at the top.
public final class FlippedView: NSView { public override var isFlipped: Bool { true } }

/// Stacks `views` top to bottom, each the full width. The one without a height of its own takes the rest (a body under
/// or over a bar). Every mode view uses it.
@MainActor
public func stacked(_ views: NSView...) -> NSView {
    let column = NSView()
    var above = column.topAnchor
    for view in views {
        view.translatesAutoresizingMaskIntoConstraints = false
        column.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: above), view.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: column.trailingAnchor)
        ])
        above = view.bottomAnchor
    }
    above.constraint(equalTo: column.bottomAnchor).isActive = true
    return column
}

/// Bars stacked top to bottom, each the full width, where a hidden bar takes no room (`stacked` keeps its height).
@MainActor
public func bars(_ views: NSView...) -> NSStackView {
    let column = NSStackView(views: views)
    column.orientation = .vertical
    column.spacing = 0
    column.detachesHiddenViews = true
    for view in views { view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
    return column
}

extension NSStackView {
    /// `views` top to bottom, lined up on their leading edges, `spacing` apart.
    public static func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    /// How wide the views it shows are side by side, whatever room it has.
    public var lineWidth: CGFloat {
        views.filter { !$0.isHidden }.reduce(-spacing) { $0 + $1.fittingSize.width + spacing }
    }
}

@MainActor
extension NSLayoutConstraint {
    /// Moves the constant to `constant` while `host` lays out, so what is under it slides rather than jumps: growing,
    /// over `Motion.base` easing out, and shrinking in about two thirds of that, easing in. Off screen it just changes.
    /// One that stands there, or is on its way there, is left alone. The animator says where it is going: `constant`
    /// reads as before until the screen refreshes, which it doesn't while the lid is closed.
    public func slide(to constant: CGFloat, in host: NSView?, then done: (@MainActor @Sendable () -> Void)? = nil) {
        if host?.window == nil { self.constant = constant }
        guard constant != animator().constant else {
            done?()
            return
        }
        let grows = constant > self.constant
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(grows ? Motion.base : Motion.fast)
            ctx.timingFunction = CAMediaTimingFunction(name: grows ? .easeOut : .easeIn)
            ctx.allowsImplicitAnimation = true
            animator().constant = constant
            host?.layoutSubtreeIfNeeded()
        } completionHandler: {
            MainActor.assumeIsolated { done?() }   // AppKit runs the completion handler on the main thread
        }
    }
}
