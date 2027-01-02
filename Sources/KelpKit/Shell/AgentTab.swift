// The user's agent at the edge of a page that is alone in the window: its logo and its state in a bulge of the edge,
// the way back to its chat, and a place to drop something for it. Over Agents Overview it is the way back there.
import AppKit
import Core
import DesignKit
import WorkbenchKit

@MainActor
@_spi(Window) public final class AgentTab: NSView {
    /// How far it comes out over the page and how tall it is, at rest and with something it takes over it.
    nonisolated static let rest = CGSize(width: 20, height: 68)
    private static let open = CGSize(width: 32, height: 82)
    /// How far from its middle it runs straight out, at rest.
    nonisolated static let flat: CGFloat = 17
    /// What the glow needs round it.
    private static let room: CGFloat = 14
    static let size = CGSize(width: Card.gap + open.width + room, height: open.height + 2 * room)
    /// The middle of its logo, from the page's edge: the middle of the bulge and of the window's own edge beside it.
    nonisolated static let logoAt: CGFloat = 6
    /// How far the pointer goes with the button down before it pulls the wall.
    private static let slack: CGFloat = 3

    let app: AppModel
    private let grip: SideGrip
    /// The window's own surface, which bulges.
    private let ground = NSVisualEffectView(), backdrop = Backdrop(), cut = CAShapeLayer()
    private let light = CALayer(), shade = CALayer(), line = CAShapeLayer()
    /// What is dragged is taken here: AppKit asks the view that says it takes things by its frame, and round the bulge
    /// that is the page.
    private let catcher = Catcher()
    private let logo = NSImageView(), mark = StatusMark(.corner)
    private let outline = NSView()   // a view: a layer alone would lie under the ground
    private(set) lazy var card = app.workbench.card()
    package private(set) var agent: Session?
    /// The screen it leads back to in place of a chat; `agent` is then the one that screen talks through, if any.
    private(set) var screen: String?
    private var down: NSEvent?, pulls = false
    private(set) var isOpen = false { didSet { if isOpen != oldValue { shape() } } }

    /// What two fingers pull out of it with the logo, and how much of the bulge is left meanwhile.
    package let sign = PullSign(.left)
    private var left: CGFloat = 1 { didSet { if left != oldValue { shape(fades: false) } } }

    package init(app: AppModel, grip: SideGrip) {
        (self.app, self.grip) = (app, grip)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        isHidden = true
        light.masksToBounds = true   // no light on the window's own edge
        light.addSublayer(shade)
        layer?.addSublayer(light)
        ground.material = .sidebar
        ground.blendingMode = .behindWindow
        pin(ground)
        outline.wantsLayer = true
        outline.layer?.addSublayer(line)
        backdrop.layer?.mask = cut
        for part in [backdrop, outline, logo, mark, catcher] { addSubview(part) }
        catcher.tab = self
        mark.translatesAutoresizingMaskIntoConstraints = true
        mark.announces = false
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.unregisterDraggedTypes()   // an image view takes files by itself
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        trackPointer([.mouseMoved, .activeInActiveApp])
        sign.go = { app.workbench.goToAgent() }
        sign.onMove = { [weak self] in self?.left = $0.bulge }
        track(owner: self) {
            Values(app.workbench.chatAtEdge, app.workbench.screenAtEdge)
        } changed: { [weak self] _ in
            self?.show(app.workbench.chatAtEdge, app.workbench.screenAtEdge)
        }
        track(owner: self) {
            app.themes.look
        } changed: { [weak self] in
            self?.backdrop.show($0)
            self?.ground.state = $0.surfaceState
            self?.shape()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ next: Session?, _ screen: String?) {
        let isOther = next?.id != agent?.id || screen != self.screen
        if isOther { card?.close() }
        let was = agent?.shownStatus, wasHidden = isHidden, look = screen.flatMap(app.extensions.ownScreen)
        (agent, self.screen) = (next, screen)
        isHidden = next == nil && look == nil
        guard !isHidden else { return sign.putAway() }
        let words = look?.title ?? next.map(app.catalog.displayName) ?? ""
        let isPaused = look == nil && next?.shownStatus == .paused
        logo.image = look == nil ? next.flatMap { app.catalog.icon($0.agent) } : look?.icon
        logo.alphaValue = isPaused ? Metrics.unavailable : 1
        logo.contentTintColor = look == nil ? nil : .labelColor   // a symbol, which is fainter by itself
        mark.unread = next?.unread == true
        mark.status = next?.shownStatus ?? .idle
        mark.follow(next)
        setAccessibilityLabel(String(localized: "Back to \(words)"))
        sign.show(logo.image, words, isDimmed: isPaused)
        setAccessibilityValue(next?.shownStatus.words)
        // Its words change all the time while it works: only another look is drawn anew.
        if wasHidden || isOther || was != next?.shownStatus { shape() }
    }

    // MARK: its shape

    /// Its edge over the page, from the top down, `Card.gap` in from the view's own: one smooth line. `flat`: how far
    /// from the middle it runs straight out.
    static func edge(_ size: CGSize, middle: CGFloat, flat: CGFloat) -> CGPath {
        let path = CGMutablePath(), out = size.width, tall = size.height / 2
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: Card.gap + x, y: middle + y) }
        let foot = min(tall - flat, out * 0.42), end = min(flat, out - foot), rise = flat + (tall - flat) * 0.35
        path.move(to: at(0, -tall))
        path.addCurve(to: at(foot, -flat), control1: at(0, -rise), control2: at(foot * 0.3, -flat))
        path.addLine(to: at(out - end, -flat))
        path.addCurve(to: at(out, 0), control1: at(out - end * 0.4, -flat), control2: at(out, -flat * 0.55))
        path.addCurve(to: at(out - end, flat), control1: at(out, flat * 0.55), control2: at(out - end * 0.4, flat))
        path.addLine(to: at(foot, flat))
        path.addCurve(to: at(0, tall), control1: at(foot * 0.3, flat), control2: at(0, rise))
        return path
    }
    /// It closes behind the logo that is pulled out. With less motion it only fades.
    private func shape(fades: Bool = true) {
        alphaValue = Motion.reduced ? left : 1
        light.frame = bounds.divided(atDistance: Card.gap, from: .minXEdge).remainder
        for part in [backdrop, outline] { part.frame = bounds }
        let k = Motion.reduced ? 1 : left, open = bulge, half = Self.flat * open.height / Self.rest.height
        let size = CGSize(width: open.width * k, height: 48 + (open.height - 48) * k)
        let edge = Self.edge(size, middle: bounds.midY, flat: half)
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
        cut.path = whole
        catcher.frame = solid
        if window != nil, fades { crossfade(Motion.fast) }
        let asks = agent?.shownStatus == .waiting && !isOpen
        CATransaction.still {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                line.path = edge
                line.fillColor = isOpen ? NSColor.fillRest.cgColor : nil
                line.strokeColor = asks ? NSColor.needsYou.cgColor : isOpen ? NSColor.secondaryLabelColor.cgColor : nil
                line.lineWidth = asks ? Metrics.strokeBold : Metrics.underline
                shade.shadowColor = asks ? NSColor.needsYou.cgColor : NSColor.black.cgColor
            }
            line.opacity = Float(k)
            var over = CGAffineTransform(translationX: -Card.gap, y: 0)
            shade.shadowPath = whole.copy(using: &over)
            shade.shadowOffset = .zero
            (shade.shadowRadius, shade.shadowOpacity) = asks ? (Metrics.iconGlow, 0.95) : (Metrics.lineGap, 0.25)
        }
        let side = Metrics.appIcon
        logo.frame = NSRect(
            x: isOpen ? 14 : Card.gap + Self.logoAt - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        let small = mark.fittingSize
        mark.frame = NSRect(
            x: logo.frame.maxX - small.width + Metrics.lineGap, y: logo.frame.minY - Metrics.lineGap,
            width: small.width, height: small.height)
        logo.isHidden = left < 1   // the sign has it
        mark.alphaValue = k
    }
    private var bulge: CGSize { isOpen ? Self.open : Self.rest }
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        shape()
    }
    /// The bulge and the edge beside it. What the glow stands on is the page's.
    var solid: NSRect {
        let size = bulge
        return NSRect(x: 0, y: bounds.midY - size.height / 2, width: Card.gap + size.width, height: size.height)
    }
    /// Whether a place in the window is on it.
    package func holds(_ point: NSPoint) -> Bool { !isHidden && solid.contains(convert(point, from: nil)) }
    package var solidInWindow: NSRect { convert(solid, to: nil) }

    /// Two fingers went so far to the right since they came down.
    func pull(by travel: CGFloat) {
        guard !isHidden else { return }
        if !sign.isPulled { card?.close() }
        sign.pull(by: travel)
    }

    // MARK: the pointer

    public override var mouseDownCanMoveWindow: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, !isHidden else { return nil }
        return solid.contains(convert(point, from: superview)) ? self : nil
    }
    public override func resetCursorRects() { addCursorRect(solid, cursor: .pointingHand) }
    public override func mouseMoved(with event: NSEvent) { point(event) }
    public override func mouseEntered(with event: NSEvent) { point(event) }
    public override func mouseExited(with event: NSEvent) { card?.hover(nil, rect: .zero, in: self) }
    private func point(_ event: NSEvent) {
        // The list slid out lies over it, and its rows have cards of their own.
        let isOn = window?.contentView?.superview?.hitTest(event.locationInWindow) === self
        let kind = isOn && screen == nil ? agent.map { SidebarItem.Kind.agent($0.id) } : nil
        card?.hover(kind, rect: solid, in: self)
    }

    public override func mouseDown(with event: NSEvent) {
        card?.close()
        (down, pulls) = (event, false)
    }
    /// Pulled, it is the wall: the chat comes beside the page.
    public override func mouseDragged(with event: NSEvent) {
        guard let down else { return }
        if !pulls {
            guard abs(event.locationInWindow.x - down.locationInWindow.x) > Self.slack else { return }
            pulls = true
            grip.mouseDown(with: down)
        }
        grip.mouseDragged(with: event)
    }
    public override func mouseUp(with event: NSEvent) {
        defer { (down, pulls) = (nil, false) }
        if pulls { return grip.mouseUp(with: event) }
        if down != nil, holds(event.locationInWindow) { go(beside: event.modifierFlags.contains(.option)) }
    }
    public override func accessibilityPerformPress() -> Bool {
        go(beside: false)
        return true
    }
    /// To the chat, or to its question where the user is, or to the screen. `beside`: it comes beside the page.
    func go(beside: Bool) {
        let bench = app.workbench
        if beside { return bench.see(.both) }
        guard screen == nil, let agent else { return bench.goToAgent() }
        if agent.shownStatus == .waiting, let window,
            bench.answerHere?(agent, .clicked(window.convertToScreen(solidInWindow))) == true
        {
            return
        }
        bench.focus(session: agent.id)
    }

    // MARK: what is dropped

    /// A chat that asks something takes nothing: it would be typed into its question. Nor does a screen.
    private func takes(_ drag: NSDraggingInfo) -> Bool {
        screen == nil && holds(drag.draggingLocation) && agent.map { $0.status != .waiting } == true
    }
    fileprivate func over(_ drag: NSDraggingInfo?) -> NSDragOperation {
        isOpen = drag.map(takes) == true
        return isOpen ? .copy : []
    }
    /// It goes in the chat's message, not sent, and the user stays on the page.
    fileprivate func take(_ sender: NSDraggingInfo) -> Bool {
        defer { isOpen = false }
        guard takes(sender), let agent else { return false }
        let name = app.catalog.displayName(agent)
        let told: @MainActor (Bool) -> Void = { [app] isIn in
            Banner.show(
                isIn
                    ? String(localized: "Added to the message to \(name)")
                    : String(localized: "Couldn’t add it to the message to \(name)"),
                style: isIn ? .done : .error,
                action: (String(localized: "Show"), { app.workbench.focus(session: agent.id) }))
        }
        let isTaken = app.workbench.takeDrop?(agent.id, sender.draggingPasteboard, told) == true
        app.workbench.place?.focus()
        if !isTaken { told(false) }
        return isTaken
    }
}

/// Where the tab takes what is dropped.
@MainActor
private final class Catcher: NSView {
    weak var tab: AgentTab?
    init() {
        super.init(frame: .zero)
        registerForDraggedTypes(NSPasteboard.PasteboardType.toAMessage)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { tab?.over(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { _ = tab?.over(nil) }
    override func draggingEnded(_ sender: NSDraggingInfo) { _ = tab?.over(nil) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { tab?.take(sender) == true }
}

extension Workbench {
    /// The screen of its own (Agents Overview) that a page alone in the main window hides: the way back leads there.
    var screenAtEdge: String? {
        guard sight == .web, let page, app.extensions.ownScreen(page) != nil else { return nil }
        return page
    }
    /// The chat whose state the tab at the page's edge shows: the user's agent, or the one Agents Overview talks
    /// through.
    @_spi(Window) public var chatAtEdge: Session? { screenAtEdge == TabURI.overview ? overviewChat : agentAtEdge }
    /// The user's agent while a page alone in the main window hides its chat: the one used last there.
    var agentAtEdge: Session? {
        guard sight == .web, screenAtEdge == nil, let main = mainWorkspaceId else { return nil }
        // While a group's own window has the keys, `lastSession` is that group's.
        let last =
            main == workspaceId ? lastSession : layouts[main].focusedGroup?.selectedTab.map { TabURI.body($0.uri) }
        guard let agent = agent(in: main, last: last), agent.isChat, agent.status != .exited else { return nil }
        return agent
    }
}
