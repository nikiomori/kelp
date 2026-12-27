// The user's agent at the edge of a page that is alone in the window: its logo and its state in a bulge of the edge,
// the way back to its chat, and a place to drop something for it.
import AppKit
import Core
import DesignKit
import WorkbenchKit

@MainActor
final class AgentTab: NSView {
    /// How far it comes out over the page and how tall it is, at rest and with something it takes over it.
    nonisolated static let rest = CGSize(width: 20, height: 68)
    private static let open = CGSize(width: 32, height: 82)
    /// What the glow needs round it.
    private static let room: CGFloat = 14
    static let size = CGSize(width: Card.gap + open.width + room, height: open.height + 2 * room)
    /// From the end of the bulge to what is in it, while it's pulled out (AgentTab+Pull.swift).
    nonisolated static let inset: CGFloat = 15
    private static let mostName: CGFloat = 200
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
    private let logo = NSImageView(), mark = StatusMark(.corner), name = NSTextField(labelWithString: "")
    private let outline = NSView()   // a view: a layer alone would lie under the ground
    private(set) lazy var card = HoverCard(app: app)
    private(set) var agent: Session?
    private var down: NSEvent?, pulls = false
    private(set) var isOpen = false { didSet { if isOpen != oldValue { shape() } } }

    /// Whether two fingers pull it, whether letting go now shows the chat, and whether the trackpad told so.
    var isPulled = false, isReady = false, hasTapped = false
    var haptics: NSHapticFeedbackPerformer = NSHapticFeedbackManager.defaultPerformer
    /// How it stands out now, and where that goes, a step with each frame.
    var shown = Pull() { didSet { if shown != oldValue { stretch(from: oldValue) } } }
    var aim = Pull(), ticks: CADisplayLink?, ticked: CFTimeInterval = 0

    init(app: AppModel, grip: SideGrip) {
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
        for part in [backdrop, outline, logo, name, mark, catcher] { addSubview(part) }
        catcher.tab = self
        mark.translatesAutoresizingMaskIntoConstraints = true
        mark.announces = false
        name.font = .ui(TextSize.body, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.alphaValue = 0
        name.setAccessibilityElement(false)   // the tab says it
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.unregisterDraggedTypes()   // an image view takes files by itself
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        trackPointer([.mouseMoved, .activeInActiveApp])
        track(owner: self) {
            app.workbench.agentAtEdge
        } changed: { [weak self] in
            self?.show($0)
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

    private func show(_ next: Session?) {
        if next?.id != agent?.id { card.close() }
        let was = agent, wasHidden = isHidden
        agent = next
        isHidden = next == nil
        guard let next else {
            (isPulled, isReady, hasTapped, aim) = (false, false, false, Pull())
            return land()
        }
        let words = app.catalog.displayName(next), isPaused = next.shownStatus == .paused
        logo.image = app.catalog.icon(next.agent)
        logo.alphaValue = isPaused ? Metrics.unavailable : 1
        mark.unread = next.unread
        mark.status = next.shownStatus
        mark.follow(next)
        setAccessibilityLabel(String(localized: "Back to \(words)"))
        name.stringValue = words
        setAccessibilityValue(next.shownStatus.words)
        // Its words change all the time while it works: only another look is drawn anew.
        if wasHidden || was?.id != next.id || was?.shownStatus != next.shownStatus { shape() }
    }

    // MARK: its shape

    /// Its edge over the page, from the top down, `Card.gap` in from the view's own. Pulled out, it gets a round end:
    /// `drawn` is how much of that it has.
    static func edge(_ size: CGSize, middle: CGFloat, drawn: CGFloat = 0) -> CGPath {
        let path = CGMutablePath(), out = size.width, k = size.height / rest.height
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: Card.gap + x, y: middle + y * k) }
        let turn = CGPoint(x: out * (0.42 - 0.08 * drawn), y: 18 - drawn), end = 5 * (1 - drawn)
        let foot = CGPoint(x: 1.5 + 0.5 * drawn, y: 21 - drawn)
        let shoulder = CGPoint(x: out * (0.85 - 0.05 * drawn), y: 15 - drawn)
        path.move(to: at(0, -34))
        path.addCurve(to: at(turn.x, -turn.y), control1: at(0.5, -25), control2: at(foot.x, -foot.y))
        path.addCurve(to: at(out, -end), control1: at(shoulder.x, -shoulder.y), control2: at(out, -11))
        path.addLine(to: at(out, end))
        path.addCurve(to: at(turn.x, turn.y), control1: at(out, 11), control2: at(shoulder.x, shoulder.y))
        path.addCurve(to: at(0, 34), control1: at(foot.x, foot.y), control2: at(0.5, 25))
        return path
    }
    private func shape() {
        light.frame = bounds.divided(atDistance: Card.gap, from: .minXEdge).remainder
        for part in [backdrop, outline] { part.frame = bounds }
        let size = bulge, edge = Self.edge(size, middle: bounds.midY, drawn: shown.drawn), isLit = isOpen || isReady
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
        if window != nil, !isStretched { crossfade(Motion.fast) }
        let asks = agent?.shownStatus == .waiting && !isLit
        CATransaction.still {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                line.path = edge
                line.fillColor = isLit ? NSColor.fillRest.cgColor : nil
                line.strokeColor = asks ? NSColor.needsYou.cgColor : isLit ? NSColor.secondaryLabelColor.cgColor : nil
                line.lineWidth = asks ? Metrics.strokeBold : Metrics.underline
                shade.shadowColor = asks ? NSColor.needsYou.cgColor : NSColor.black.cgColor
            }
            var over = CGAffineTransform(translationX: -Card.gap, y: 0)
            shade.shadowPath = whole.copy(using: &over)
            shade.shadowOffset = .zero
            (shade.shadowRadius, shade.shadowOpacity) = asks ? (Metrics.iconGlow, 0.95) : (Metrics.lineGap, 0.25)
        }
        let side = Metrics.appIcon, words = nameWidth, tall = name.fittingSize.height
        // With the name in, what is in the bulge goes back from its end by as much.
        let end = Card.gap + size.width - Self.inset - side - shown.label * (Metrics.gapWide + words + Self.inset)
        let x = isOpen ? 14 : max(Metrics.gap, end)
        logo.frame = NSRect(x: x, y: bounds.midY - side / 2, width: side, height: side)
        name.frame = NSRect(
            x: logo.frame.maxX + Metrics.gapWide, y: (bounds.midY - tall / 2).rounded(), width: words, height: tall)
        name.alphaValue = shown.label
        let small = mark.fittingSize
        mark.frame = NSRect(
            x: logo.frame.maxX - small.width + Metrics.lineGap, y: logo.frame.minY - Metrics.lineGap,
            width: small.width, height: small.height)
    }
    private var isStretched: Bool { shown != Pull() }
    private var bulge: CGSize { isStretched ? shown.size : isOpen ? Self.open : Self.rest }
    /// How much of the chat's name it has room for.
    var nameWidth: CGFloat { min(name.fittingSize.width.rounded(.up), Self.mostName) }
    /// The view grows about its middle while it's out, and is small again after: what it covers is the page's.
    private func stretch(from old: Pull) {
        let isOut = isStretched
        if isOut != (old != Pull()) {
            let most = Pull(.infinity, name: Self.mostName).size, middle = frame.midY
            let size =
                isOut
                ? CGSize(width: most.width + Card.gap + Self.room, height: most.height + 2 * Self.room) : Self.size
            frame = NSRect(x: frame.minX, y: middle - size.height / 2, width: size.width, height: size.height)
        }
        shape()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        shape()
    }
    /// The bulge and the edge beside it. What the glow stands on is the page's.
    var solid: NSRect {
        let size = bulge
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
        // The list slid out lies over it, and its rows have cards of their own.
        let isOn = window?.contentView?.superview?.hitTest(event.locationInWindow) === self
        let kind = isOn ? agent.map { SidebarItem.Kind.agent($0.id) } : nil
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
            bench.answerHere?(agent, .clicked(window.convertToScreen(solidInWindow))) == true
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
    fileprivate func over(_ drag: NSDraggingInfo?) -> NSDragOperation {
        isOpen = drag.map(takes) == true
        return isOpen ? .copy : []
    }
    /// It goes in the chat's message, not sent, and the user stays on the page.
    fileprivate func take(_ sender: NSDraggingInfo) -> Bool {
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

/// Where the tab takes what is dropped.
@MainActor
private final class Catcher: NSView {
    weak var tab: AgentTab?
    init() {
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .URL, .png, .tiff, .string])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { tab?.over(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { _ = tab?.over(nil) }
    override func draggingEnded(_ sender: NSDraggingInfo) { _ = tab?.over(nil) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { tab?.take(sender) == true }
}

extension Workbench {
    /// The user's agent while a page alone in the main window hides its chat: the one used last there.
    var agentAtEdge: Session? {
        guard sight == .web, let main = mainWorkspaceId else { return nil }
        // While a group's own window has the keys, `lastSession` is that group's.
        let last =
            main == workspaceId ? lastSession : layouts[main].focusedGroup?.selectedTab.map { TabURI.body($0.uri) }
        guard let agent = agent(in: main, last: last), agent.isChat, agent.status != .exited else { return nil }
        return agent
    }
}
