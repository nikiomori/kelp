// The user's agent at the edge of a page that is alone in the window: its logo and its state in a bulge of the edge,
// the way back to its chat, and a place to drop something for it.
import AppKit
import Core
import DesignKit
import WorkbenchKit

@MainActor
final class AgentTab: NSView {
    /// How far it comes out over the page and how tall it is, at rest and with something it takes over it.
    private static let rest = CGSize(width: 20, height: 68), open = CGSize(width: 32, height: 82)
    /// What the glow needs round it.
    private static let room: CGFloat = 14
    static let size = CGSize(width: Card.gap + open.width + room, height: open.height + 2 * room)
    /// How far the pointer goes with the button down before it pulls the wall.
    private static let slack: CGFloat = 3

    private let app: AppModel, grip: SideGrip
    /// The window's own surface, which bulges.
    private let ground = NSVisualEffectView(), light = CALayer(), shade = CALayer(), line = CAShapeLayer()
    private let logo = NSImageView(), mark = StatusMark(.corner)
    private lazy var card = HoverCard(app: app)
    private(set) var agent: Session?
    private var down: NSEvent?, pulls = false
    private(set) var isOpen = false { didSet { if isOpen != oldValue { shape() } } }

    init(app: AppModel, grip: SideGrip) {
        (self.app, self.grip) = (app, grip)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        isHidden = true
        light.masksToBounds = true   // no light on the window's own edge
        light.frame = bounds.divided(atDistance: Card.gap, from: .minXEdge).remainder
        light.addSublayer(shade)
        layer?.addSublayer(light)
        ground.material = .sidebar
        ground.blendingMode = .behindWindow
        pin(ground)
        let outline = NSView(frame: bounds)   // a view: a layer alone would lie under the ground
        outline.wantsLayer = true
        outline.layer?.addSublayer(line)
        for part in [outline, logo, mark] { addSubview(part) }
        mark.translatesAutoresizingMaskIntoConstraints = true
        mark.announces = false
        logo.imageScaling = .scaleProportionallyUpOrDown
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        registerForDraggedTypes([.fileURL, .URL, .png, .tiff, .string])
        _ = trackPointer(.activeInActiveApp)
        track(owner: self) {
            app.workbench.agentAtEdge
        } changed: { [weak self] in
            self?.show($0)
        }
        track(owner: self, now: false) {
            app.themes.look
        } changed: { [weak self] _ in
            self?.shape()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ next: Session?) {
        if next?.id != agent?.id { card.close() }
        agent = next
        isHidden = next == nil
        guard let next else { return }
        let name = app.catalog.displayName(next), isPaused = next.shownStatus == .paused
        logo.image = app.catalog.icon(next.agent)
        logo.alphaValue = isPaused ? Metrics.unavailable : 1
        mark.unread = next.unread
        mark.status = next.shownStatus
        mark.follow(next)
        setAccessibilityLabel(String(localized: "Back to \(name)"))
        setAccessibilityValue(next.shownStatus.words)
        shape()
    }

    // MARK: its shape

    /// Its edge over the page, from the top down, `Card.gap` in from the view's own.
    static func edge(_ size: CGSize, middle: CGFloat) -> CGPath {
        let path = CGMutablePath(), out = size.width, k = size.height / rest.height
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: Card.gap + x, y: middle + y * k) }
        path.move(to: at(0, -34))
        path.addCurve(to: at(out * 0.42, -18), control1: at(0.5, -25), control2: at(1.5, -21))
        path.addCurve(to: at(out, -5), control1: at(out * 0.85, -15), control2: at(out, -11))
        path.addLine(to: at(out, 5))
        path.addCurve(to: at(out * 0.42, 18), control1: at(out, 11), control2: at(out * 0.85, 15))
        path.addCurve(to: at(0, 34), control1: at(1.5, 21), control2: at(0.5, 25))
        return path
    }
    private func shape() {
        let size = isOpen ? Self.open : Self.rest, edge = Self.edge(size, middle: bounds.midY)
        let whole = CGMutablePath()   // with the part on the window's edge, over the handle there
        whole.addPath(edge)
        whole.addLine(to: CGPoint(x: 0, y: bounds.midY + size.height / 2))
        whole.addLine(to: CGPoint(x: 0, y: bounds.midY - size.height / 2))
        whole.closeSubpath()
        ground.maskImage = NSImage(size: bounds.size, flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(cgPath: whole).fill()
            return true
        }
        if window != nil { crossfade(Motion.fast) }
        let asks = agent?.shownStatus == .waiting && !isOpen
        CATransaction.still {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                line.path = edge
                line.fillColor = isOpen ? NSColor.fillRest.cgColor : nil
                line.strokeColor = asks ? NSColor.needsYou.cgColor : isOpen ? NSColor.secondaryLabelColor.cgColor : nil
                line.lineWidth = asks ? Metrics.strokeBold : Metrics.underline
                shade.shadowColor = asks ? NSColor.needsYou.cgColor : NSColor.black.cgColor
            }
            var over = CGAffineTransform(translationX: -Card.gap, y: 0)
            shade.shadowPath = whole.copy(using: &over)
            shade.shadowOffset = .zero
            (shade.shadowRadius, shade.shadowOpacity) = asks ? (Metrics.iconGlow, 0.95) : (Metrics.lineGap, 0.25)
        }
        let side = Metrics.appIcon, x = isOpen ? 14 : Metrics.gap
        logo.frame = NSRect(x: x, y: bounds.midY - side / 2, width: side, height: side)
        let small = mark.fittingSize
        mark.frame = NSRect(
            x: logo.frame.maxX - small.width + Metrics.lineGap, y: logo.frame.minY - Metrics.lineGap,
            width: small.width, height: small.height)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        shape()
    }
    /// The bulge and the edge beside it. What the glow stands on is the page's.
    var solid: NSRect {
        let size = isOpen ? Self.open : Self.rest
        return NSRect(x: 0, y: bounds.midY - size.height / 2, width: Card.gap + size.width, height: size.height)
    }
    /// Whether a place in the window is on it.
    func holds(_ point: NSPoint) -> Bool { !isHidden && solid.contains(convert(point, from: nil)) }
    var solidInWindow: NSRect { convert(solid, to: nil) }

    // MARK: the pointer

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, !isHidden else { return nil }
        return solid.contains(convert(point, from: superview)) ? self : nil
    }
    override func resetCursorRects() { addCursorRect(solid, cursor: .pointingHand) }
    override func mouseMoved(with event: NSEvent) { point(event) }
    override func mouseEntered(with event: NSEvent) { point(event) }
    override func mouseExited(with event: NSEvent) { card.hover(nil, rect: .zero, in: self) }
    private func point(_ event: NSEvent) {
        let kind = holds(event.locationInWindow) ? agent.map { SidebarItem.Kind.agent($0.id) } : nil
        card.hover(kind, rect: solid, in: self)
    }

    override func mouseDown(with event: NSEvent) {
        card.close()
        (down, pulls) = (event, false)
    }
    /// Pulled, it is the wall: the chat comes beside the page.
    override func mouseDragged(with event: NSEvent) {
        guard let down else { return }
        if !pulls {
            guard abs(event.locationInWindow.x - down.locationInWindow.x) > Self.slack else { return }
            pulls = true
            grip.mouseDown(with: down)
        }
        grip.mouseDragged(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        defer { (down, pulls) = (nil, false) }
        if pulls { return grip.mouseUp(with: event) }
        if down != nil, holds(event.locationInWindow) { go(beside: event.modifierFlags.contains(.option)) }
    }
    override func accessibilityPerformPress() -> Bool {
        go(beside: false)
        return true
    }
    /// To the chat, or to its question where the user is. `beside`: the chat comes beside the page.
    func go(beside: Bool) {
        guard let agent else { return }
        let bench = app.workbench
        if beside { return bench.see(.both) }
        if agent.shownStatus == .waiting, let window,
            bench.answerHere?(agent, .beside(window.convertToScreen(solidInWindow))) == true
        {
            return
        }
        bench.focus(session: agent.id)
    }

    // MARK: what is dropped

    /// A chat that asks something takes nothing: it would be typed into its question.
    private func takes(_ drag: NSDraggingInfo) -> Bool {
        holds(drag.draggingLocation) && agent.map { $0.status != .waiting } == true
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        isOpen = takes(sender)
        return isOpen ? .copy : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { isOpen = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { isOpen = false }
    /// It goes in the chat's message, not sent, and the user stays on the page.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { isOpen = false }
        guard takes(sender), let agent else { return false }
        let name = app.catalog.displayName(agent)
        let isIn = app.workbench.takeDrop?(agent.id, sender.draggingPasteboard) == true
        app.workbench.place?.focus()
        Banner.show(
            isIn
                ? String(localized: "Added to the message to \(name)")
                : String(localized: "Couldn’t add it to the message to \(name)"),
            style: isIn ? .done : .error,
            action: (String(localized: "Show"), { [app] in app.workbench.focus(session: agent.id) }))
        return isIn
    }
}

extension Workbench {
    /// The user's agent while a page alone hides its chat: the one used last.
    var agentAtEdge: Session? {
        guard sight == .web, let agent = agentInFront, agent.isChat, agent.status != .exited else { return nil }
        return agent
    }
}
