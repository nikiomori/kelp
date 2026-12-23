import AppKit

/// Every card Kelp opens: under what opened it (the branch chip) or beside it (a sidebar row), on the cards' ground
/// (`CardGround`) with a hairline, a shadow and the cards' corners, and no arrow. To whoever shows it, it is an
/// `NSPopover`: it is made, shown, sized and closed as one. But macOS 26 draws its popovers in clear glass that the
/// code under a card shows through, so the card is a window of Kelp's own. `behavior` keeps its meaning: a transient
/// or semi-transient card closes at a click outside it and when Kelp goes to the back, and only a transient one takes
/// the keys (a field in it); an application-defined one (a hover card) closes when its owner says.
@MainActor
open class KelpCard: NSPopover {
    /// Where a card goes against what opened it.
    public enum Side: Equatable, Sendable { case below, above, after, before }

    private var panel: CardPanel?
    private var size = NSSize.zero
    private var anchor = NSRect.zero, side = Side.below
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var sizing: NSKeyValueObservation?
    private var grown: NSObjectProtocol?

    override open var isShown: Bool { panel != nil }

    override open var contentSize: NSSize {
        get { size }
        set {
            guard newValue != size else { return }
            size = newValue
            place()
        }
    }

    override open var contentViewController: NSViewController? {
        didSet { install() }
    }

    override open func show(relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge) {
        guard let parent = positioningView.window, contentViewController != nil else { return }
        // As the system's: an empty rect stands for the whole view.
        let rect = positioningRect.isEmpty ? positioningView.bounds : positioningRect
        anchor = parent.convertToScreen(positioningView.convert(rect, to: nil))
        side = Self.side(preferredEdge, flipped: positioningView.isFlipped)
        if let panel {
            panel.appearance = positioningView.effectiveAppearance
            install()
            place()
            return
        }
        let card = CardPanel(keys: behavior == .transient)
        card.appearance = positioningView.effectiveAppearance
        card.onCancel = { [weak self] in self?.close() }
        panel = card
        install()
        place()
        parent.addChildWindow(card, ordered: .above)
        if card.keys { card.makeKey() }
        if animates && !Motion.reduced {
            card.alphaValue = 0
            NSAnimationContext.runAnimationGroup {
                $0.duration = Motion.fast
                card.animator().alphaValue = 1
            }
        }
        watch(parent)
    }

    override open func close() { dismiss() }
    override open func performClose(_ sender: Any?) { dismiss() }

    private func dismiss() {
        guard let card = panel else { return }
        panel = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        sizing = nil
        grown.map(NotificationCenter.default.removeObserver)
        grown = nil
        let parent = card.parent
        let wasKey = card.isKeyWindow
        parent?.removeChildWindow(card)
        if wasKey { parent?.makeKey() }
        if animates && !Motion.reduced {
            NSAnimationContext.runAnimationGroup {
                $0.duration = Motion.hoverOut
                card.animator().alphaValue = 0
            } completionHandler: {
                MainActor.assumeIsolated { card.orderOut(nil) }   // AppKit calls it on the main thread
            }
        } else {
            card.orderOut(nil)
        }
        // NSPopover hands its delegate the notifications it posts, as NSWindow does.
        NotificationCenter.default.post(name: NSPopover.didCloseNotification, object: self)
    }

    /// Puts the content in the card, and follows the size it asks for, as the system's popover does.
    private func install() {
        guard let panel, let controller = contentViewController else { return }
        let view = controller.view
        let asked = controller.preferredContentSize
        if asked != .zero { size = asked } else if size == .zero { size = view.fittingSize }
        if view.superview !== panel.ground {
            // The card takes its size first: content put in a card not sized yet is laid out at none, its middle on
            // the card's top edge, and shows there for a frame before it drops into place.
            place()
            view.frame = panel.ground.bounds
            panel.ground.hold(view)
            follow(view)
        }
        sizing = controller.observe(\.preferredContentSize, options: [.new]) { [weak self] _, change in
            // KVO calls this on the thread that set the size, which is the main one for a view controller's.
            MainActor.assumeIsolated {
                guard let self, let new = change.newValue, new != .zero else { return }
                self.contentSize = new
            }
        }
    }

    /// Follows the size the content takes as it changes, which is how a SwiftUI card asks for one: its
    /// `preferredContentSize` changes without telling its observers.
    private func follow(_ view: NSView) {
        grown.map(NotificationCenter.default.removeObserver)
        view.postsFrameChangedNotifications = true
        grown = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: view, queue: nil
        ) { [weak self, weak view] _ in
            // Posted on the main thread, in the middle of a layout: the card moves once it is over.
            MainActor.assumeIsolated {
                _ = Task { @MainActor in
                    guard let self, let view, let panel = self.panel, view.superview === panel.ground else { return }
                    // A content stretched to the card asks for nothing.
                    if view.frame.size != panel.ground.bounds.size { self.contentSize = view.frame.size }
                }
            }
        }
    }

    /// Sizes and places the card. Once it is up, an `animates` card grows or shrinks to a new size, as the system's
    /// popover does: its content is at the new size already, held to the card's top, and the card's edge moves.
    private func place() {
        guard let panel else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? anchor.insetBy(dx: -10_000, dy: -10_000)
        let frame = Self.frame(size, at: anchor, side, in: visible)
        guard animates, !Motion.reduced, panel.isVisible, panel.frame.size != frame.size else {
            panel.setFrame(frame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup {
            $0.duration = Motion.base
            $0.timingFunction = Motion.soft
            panel.animator().setFrame(frame, display: true)
        }
    }

    /// Closes a card at a click outside it, in Kelp or another app, and when Kelp goes to the back; any card when the
    /// window it belongs to closes.
    private func watch(_ parent: NSWindow) {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }   // posted on the main queue
            })
        guard behavior != .applicationDefined else { return }
        observers.append(
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.close() }   // posted on the main queue
            })
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: clicks,
            handler: { [weak self] event in
                // AppKit calls a local monitor on the main thread, with the event on its way to its window.
                MainActor.assumeIsolated {
                    if let self, let panel = self.panel, Self.outside(event.window, of: panel) { self.close() }
                }
                return event
            })
        {
            monitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: clicks,
            handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }   // AppKit calls a global monitor on the main thread
            })
        {
            monitors.append(global)
        }
    }

    /// Whether a click in `window` is outside the card: in another window, and not in one the card opened over itself.
    public static func outside(_ window: NSWindow?, of card: NSWindow) -> Bool {
        var shown = window
        while let current = shown {
            if current === card { return false }
            shown = current.parent
        }
        return true
    }

    /// The side a system popover's `preferredEdge` stands for, in a view that is `flipped` or not.
    public nonisolated static func side(_ edge: NSRectEdge, flipped: Bool) -> Side {
        switch edge {
        case .minY: flipped ? .above : .below
        case .maxY: flipped ? .below : .above
        case .minX: .before
        default: .after
        }
    }

    /// Where a card of `size` goes against `anchor` (both in screen points), kept in `visible`. Under or over it, its
    /// text starts where the anchor does; beside it, its top is in line with the anchor's, or its bottom where the top
    /// would run off the screen. It takes the other side when its own has no room.
    public nonisolated static func frame(_ size: NSSize, at anchor: NSRect, _ side: Side, in visible: NSRect) -> NSRect
    {
        let gap = Metrics.gap
        var origin = NSPoint.zero
        switch side {
        case .below, .above:
            let under = anchor.minY - gap - size.height, over = anchor.maxY + gap
            let fitsUnder = under >= visible.minY, fitsOver = over + size.height <= visible.maxY
            origin.y =
                side == .below ? (fitsUnder || !fitsOver ? under : over) : (fitsOver || !fitsUnder ? over : under)
            origin.x = anchor.minX - Metrics.popoverInset
        case .after, .before:
            let right = anchor.maxX + gap, left = anchor.minX - gap - size.width
            let fitsRight = right + size.width <= visible.maxX, fitsLeft = left >= visible.minX
            origin.x =
                side == .after ? (fitsRight || !fitsLeft ? right : left) : (fitsLeft || !fitsRight ? left : right)
            let top = anchor.maxY - size.height
            origin.y = top >= visible.minY ? top : anchor.minY
        }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        return NSRect(origin: origin, size: size)
    }
}

/// The window a card is: borderless, see-through round its corners, with the system's shadow, which follows them.
@MainActor
final class CardPanel: NSPanel {
    let keys: Bool
    let ground = CardGround(glass: true)
    var onCancel: () -> Void = {}

    init(keys: Bool) {
        self.keys = keys
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        contentView = ground
        setAccessibilityRole(.popover)
    }

    override var canBecomeKey: Bool { keys }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

/// What a card's content stands on: the window's ground, a hairline round it, the cards' corners (`radius`, by the
/// card's size). Everything Kelp draws that floats stands on it: a card of its own (`KelpCard`) and one in a view
/// (`FloatingCard`). `glass` is for a card in a window of its own: where the theme's window is macOS's material
/// (`NSColor.cardsAreGlass`), it is that material under a veil of the ground. A card in a view stays solid: this
/// material shows the desktop, not the page the card is on.
@MainActor
final class CardGround: NSView {
    private let glass: NSVisualEffectView?
    private let veil = NSView()
    private weak var held: NSView?

    init(radius: CGFloat = Metrics.radiusLG, glass: Bool = false) {
        self.glass = glass ? NSVisualEffectView() : nil
        super.init(frame: .zero)
        if let material = self.glass {
            material.material = .sidebar
            material.blendingMode = .behindWindow
            material.state = .active   // a card's window is seldom the key one, and is only up while it's used
            veil.wantsLayer = true
            material.pin(veil)
            pin(material)
        }
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.cornerRadius = radius
        layer?.borderWidth = Metrics.hairline
        updateLayer()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }

    /// Holds a card's content to its top and leading edges. Content of a size of its own keeps it, and the card follows
    /// (`KelpCard.follow`); content without one is stretched to the card. Below the window's own priority, so content
    /// that grows no longer resizes the window under the card's placing.
    func hold(_ view: NSView) {
        held?.removeFromSuperview()
        held = view
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let stretch = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 1)
        let bottom = view.bottomAnchor.constraint(equalTo: bottomAnchor)
        let trailing = view.trailingAnchor.constraint(equalTo: trailingAnchor)
        bottom.priority = stretch
        trailing.priority = stretch
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            view.setContentHuggingPriority(.windowSizeStayPut, for: axis)
        }
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor), view.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottom,
            trailing
        ])
    }
    /// The colours, in the card's appearance (AppKit draws a layer in it; the first time is before it has a window).
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let shown = glass != nil && NSColor.cardsAreGlass
            glass?.isHidden = !shown
            veil.layer?.backgroundColor = NSColor.cardGround.withAlphaComponent(NSColor.glassVeil).cgColor
            layer?.backgroundColor = shown ? nil : NSColor.cardGround.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
}
