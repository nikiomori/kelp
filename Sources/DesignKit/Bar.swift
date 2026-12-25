import AppKit

/// A bar over what a panel or a tab shows, with no line under it: the room does. `panel` is an inspector panel's
/// header, 36 pt, with what it shows on the left (a title, a branch, a search field) and icon buttons on the right, ⋯
/// last. `content` is a tab's toolbar (diff, Markdown, notebook, browser), 32 pt, with a little more room between its
/// controls. Heights follow the text size, as the rows do. `foot` goes under what a tab shows, 32 pt with the hairline
/// over it. `status` is the thin line of facts under an editor, a path's breadcrumbs or a chat's commands, 24 pt with
/// the hairline over it.
@MainActor
public final class Bar: NSView {
    /// The bar's controls, left to right; a flexible space sits between `leading` and `trailing`.
    public let stack: NSStackView

    public static func panel(_ leading: [NSView], _ trailing: [NSView] = [], stretching: NSView? = nil) -> Bar {
        let bar = Bar(
            height: TextSize.of(Metrics.panelHeader), gap: Metrics.gap, insets: (Metrics.inset, Metrics.insetTrailing))
        bar.set(leading, trailing, stretching: stretching)
        return bar
    }
    public static func content(_ leading: [NSView], _ trailing: [NSView] = [], stretching: NSView? = nil) -> Bar {
        let bar = Bar(
            height: TextSize.of(Metrics.contentBar), gap: Metrics.gapWide, insets: (Metrics.inset, Metrics.inset))
        bar.sizesControls = true
        bar.set(leading, trailing, stretching: stretching)
        return bar
    }
    /// A toolbar in the window's first row, over the card of what it's for: as tall as the title bar at any text size.
    public static func title(_ leading: [NSView], _ trailing: [NSView] = [], stretching: NSView? = nil) -> Bar {
        let bar = Bar(height: Metrics.titleBar, gap: Metrics.gapWide, insets: (Metrics.inset, Metrics.gapWide))
        bar.sizesControls = true
        bar.set(leading, trailing, stretching: stretching)
        return bar
    }
    /// A bar of two lines under a tab's toolbar, which says who has a page and what is happening on it.
    public static func tall(_ leading: [NSView], _ trailing: [NSView] = []) -> Bar {
        let bar = Bar(
            height: TextSize.of(Metrics.barTwoLine), gap: Metrics.gapWide, insets: (Metrics.inset, Metrics.inset))
        bar.set(leading, trailing)
        return bar
    }
    /// Whether the bar gives its system controls one size, as a tab's toolbar does, because a pop-up stayed 13 pt at
    /// small size beside 11 pt buttons.
    private var sizesControls = false

    public static func foot(_ leading: [NSView], _ trailing: [NSView] = []) -> Bar {
        let bar = Bar(
            height: TextSize.of(Metrics.contentBar), gap: Metrics.gapWide, insets: (Metrics.inset, Metrics.inset),
            lineOnTop: true)
        bar.set(leading, trailing)
        return bar
    }

    public static func status(_ leading: [NSView], _ trailing: [NSView] = []) -> Bar {
        let bar = Bar(
            height: TextSize.of(Metrics.statusBar), gap: Metrics.gap, insets: (Metrics.inset, Metrics.inset),
            lineOnTop: true)
        bar.set(leading, trailing)
        return bar
    }

    private init(height: CGFloat, gap: CGFloat, insets: (CGFloat, CGFloat), lineOnTop: Bool = false) {
        stack = BarStack()
        stack.distribution = .fill
        stack.spacing = gap
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: insets.0, bottom: 0, right: insets.1)
        // A bar narrower than its controls cuts them at its end, under the window's own size: at the stack's required
        // default, every pane's bar beside another widened the window past the screen. Below its views' 750, a view
        // given a visibility priority goes into the bar's menu first.
        stack.setClippingResistancePriority(.windowSizeStayPut - 10, for: .horizontal)
        super.init(frame: .zero)
        guard lineOnTop else {
            pin(stack)
            stack.heightAnchor.constraint(equalToConstant: height).isActive = true
            return
        }
        let line = NSBox()
        line.boxType = .separator
        for view in [stack, line] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            stack.heightAnchor.constraint(equalToConstant: height),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor), stack.topAnchor.constraint(equalTo: line.bottomAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    /// Puts these controls in the bar instead of the ones it had. The room left over goes to `stretching` (a search
    /// field, an address), or else to a space between `leading` and `trailing`.
    public func set(_ leading: [NSView], _ trailing: [NSView] = [], stretching: NSView? = nil) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let flex = stretching ?? NSView()
        flex.setContentHuggingPriority(.init(1), for: .horizontal)
        for view in (stretching == nil ? leading + [flex] + trailing : leading + trailing) {
            stack.addArrangedSubview(view)
        }
        if sizesControls { (leading + trailing).forEach(Self.small) }
        // Its icon buttons end their glyphs on the bar's insets, as its words do.
        for case let button as IconButton in leading + trailing { button.linesUpDrawn = true }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Makes push buttons, pop-ups and segments as AppKit draws them, and those in a stack among them, small, in the
    /// chrome's 11 pt. Kelp's own controls (`PointerButton`, `PointerPopUpButton`) size themselves.
    private static func small(_ view: NSView) {
        if let stack = view as? NSStackView {
            stack.arrangedSubviews.forEach(small)
            return
        }
        let push =
            (view as? NSButton).map {
                !($0 is PointerButton) && !($0 is NSPopUpButton) && $0.isBordered && $0.bezelStyle == .push
            } ?? false
        let plain = [
            ObjectIdentifier(NSPopUpButton.self), ObjectIdentifier(NSSegmentedControl.self),
            ObjectIdentifier(CapsuleSegments.self)
        ].contains(
            ObjectIdentifier(type(of: view)))
        guard push || plain, let control = view as? NSControl else { return }
        control.controlSize = .small
        control.font = .ui(TextSize.caption)
    }
}

/// A bar's row. Icon buttons side by side get less spacing, because their 22 pt squares already hold them apart: the
/// squares stand `iconGap` apart, and the stack spaces their glyphs (`alignmentRectInsets`). It is measured at each
/// layout, because a glyph moves when its button's title changes after the bar is made: measured once, while Pull and
/// Push were still empty, their arrows ended up 2 pt apart and their squares overlapped.
@MainActor
private final class BarStack: NSStackView {
    override func layout() {
        for (left, right) in zip(arrangedSubviews, arrangedSubviews.dropFirst())
        where left is IconButton && right is IconButton {
            let gap = Metrics.iconGap + left.alignmentRectInsets.right + right.alignmentRectInsets.left
            if customSpacing(after: left) != gap { setCustomSpacing(gap, after: left) }
        }
        super.layout()
    }
}
