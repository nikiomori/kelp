// Two fingers pull a round sign out of an edge: the agent's logo over a page, the page's icon over a chat. Its ring
// fills on the way; once it's full the sign says where to, and letting go goes there.
import AppKit
import DesignKit

@MainActor
@_spi(Window) public final class PullSign: NSView {
    /// Where it comes from: the page's left edge, where the agent's logo stands, or the chats' right one.
    @_spi(Window) public enum Side: Sendable { case left, right }

    /// How far it is pulled, and how much of its name shows.
    @_spi(Window) public struct Stand: Equatable {
        /// The fingers' way after which letting go goes there: about twice that of a swipe back.
        static let enough: CGFloat = 320
        /// Back under this it no longer would, so a finger that trembles at the end doesn't switch it.
        static let less: CGFloat = 290

        var travel: CGFloat = 0, label: CGFloat = 0

        /// It goes slower than the fingers, and slower the further out it is.
        var part: CGFloat { min((1 - exp(-travel / 200)) / 0.8, 1.04) }
        /// How much of the ring is full.
        var share: CGFloat { min(travel / Self.enough, 1) }
        /// How much of the edge's own bulge is left.
        var bulge: CGFloat { 1 - min(travel / 70, 1) }

        /// Part of the way to another.
        func toward(_ next: Stand, by part: CGFloat) -> Stand {
            Stand(travel: mix(travel, next.travel, part), label: mix(label, next.label, part))
        }
        func isNear(_ next: Stand) -> Bool { abs(travel - next.travel) < 1 && abs(label - next.label) < 0.02 }
    }

    /// Its circle, how far its middle goes from the edge, and its name's place from there.
    private static let radius: CGFloat = 24, reach: CGFloat = 64, nameAt: CGFloat = 20, mostName: CGFloat = 200
    /// Its ring, in from its edge, and what its shadow needs round it.
    private static let ringIn: CGFloat = 3.5, room: CGFloat = 14
    package static let size = CGSize(
        width: Card.gap + reach * 1.04 + 2 * nameAt + mostName + room, height: 2 * (radius + room))

    private let side: Side
    private let disc = CALayer(), tint = CALayer(), lit = CALayer(), track = CAShapeLayer(), ring = CAShapeLayer()
    private let icon = NSImageView(), name = NSTextField(labelWithString: "")
    /// Goes where it says, and hears how it stands with each frame.
    package var go: () -> Void = {}, onMove: (Stand) -> Void = { _ in }
    var haptics: NSHapticFeedbackPerformer = NSHapticFeedbackManager.defaultPerformer
    /// Whether the fingers have it, whether letting go now goes there, and whether the trackpad told so.
    private(set) var isPulled = false, isReady = false
    private var hasTapped = false
    /// How it stands now, and where that goes, a step with each frame.
    private(set) var shown = Stand() { didSet { if shown != oldValue { place() } } }
    private var aim = Stand(), ticks: CADisplayLink?, ticked: CFTimeInterval = 0

    package init(_ side: Side) {
        self.side = side
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        clipsToBounds = true   // it comes from behind the edge
        isHidden = true
        for part in [disc, tint, lit, track, ring] { layer?.addSublayer(part) }
        for part in [track, ring] {
            part.fillColor = nil
            part.lineWidth = Metrics.strokeBold
        }
        ring.lineCap = .round
        for part in [icon, name] as [NSView] { addSubview(part) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.unregisterDraggedTypes()   // an image view takes files by itself
        name.font = .ui(TextSize.body, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.textColor = .cardGround
        setAccessibilityElement(false)   // it says where it goes once it's far enough
        [icon, name].forEach { $0.setAccessibilityElement(false) }
    }
    required init?(coder: NSCoder) { fatalError() }
    /// What is under it is the page's, or the chat's.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Where it goes: a chat or a page. `isDimmed`: as a paused agent's logo is.
    package func show(_ image: NSImage?, _ words: String, isDimmed: Bool = false) {
        icon.image = image
        icon.alphaValue = isDimmed ? Metrics.unavailable : 1
        name.stringValue = words
        if shown != Stand() { place() }
    }

    // MARK: the fingers

    /// They went so far since they came down.
    package func pull(by travel: CGFloat) {
        isPulled = true
        let was = isReady
        isReady = travel >= (was ? Stand.less : Stand.enough)
        if isReady, !hasTapped {
            hasTapped = true
            haptics.perform(.levelChange, performanceTime: .now)
        }
        if isReady, !was { say() }
        move(to: Stand(travel: travel, label: isReady ? 1 : 0))
    }
    /// They let go: far enough out, it goes there, or else it springs back.
    package func letGo() {
        guard isPulled else { return }
        guard isReady else {
            isPulled = false
            hasTapped = false
            return move(to: Stand())
        }
        putAway()
        go()
    }
    /// It is gone at once.
    func putAway() {
        (isPulled, isReady, hasTapped, aim) = (false, false, false, Stand())
        land()
    }
    private func say() {
        guard let window else { return }
        let words = String(localized: "Back to \(name.stringValue)")
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// It follows a little behind, so that the fingers' steps, the name coming in and the way back are one movement.
    private func move(to next: Stand) {
        aim = next
        guard aim != shown else { return }
        guard let window, window.isVisible, !Motion.reduced else { return land() }
        guard ticks == nil else { return }
        // The window's: AppKit calls a view's own link only while the view shows, and this is hidden before the first.
        let link = window.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        (ticks, ticked) = (link, link.timestamp)
    }
    @objc private func tick(_ link: CADisplayLink) {
        let passed = min(max(link.targetTimestamp - ticked, 0), 0.05)
        ticked = link.targetTimestamp
        let next = shown.toward(aim, by: 1 - exp(-passed / (isPulled ? 0.03 : 0.05)))
        if next.isNear(aim) { land() } else { shown = next }
    }
    private func land() {
        ticks?.invalidate()
        ticks = nil
        shown = aim
    }

    // MARK: its look

    /// Its circle, or the capsule it is with its name, in its own view.
    private(set) var body = NSRect.zero

    private func place() {
        isHidden = shown.travel <= 0
        onMove(shown)
        // With less motion it stands in its place from the start, and only the ring goes.
        let stand = Motion.reduced ? Stand(travel: Stand.enough, label: shown.label) : shown
        let isLeft = side == .left, grown = min(stand.travel / 90, 1)
        // At the page's edge it starts inside the bulge, so it's soon whole and nothing shows through it.
        let comes = min(shown.travel / (isLeft ? 12 : 40), 1)
        let radius = isLeft ? mix(Metrics.appIcon * 0.75, Self.radius, grown) : Self.radius
        // From where the logo stands at the page's edge, or from behind the chats'.
        let out = mix(isLeft ? AgentTab.logoAt : -10, Self.reach, stand.part)
        let middle = NSPoint(x: isLeft ? Card.gap + out : bounds.maxX - out, y: bounds.midY)
        let words = min(name.fittingSize.width.rounded(.up), Self.mostName), tall = name.fittingSize.height
        let wide = stand.label * (words + 2 * Self.nameAt - Self.radius)
        body = NSRect(
            x: middle.x - radius - (isLeft ? 0 : wide), y: middle.y - radius, width: 2 * radius + wide,
            height: 2 * radius)
        CATransaction.still {
            for part in [disc, tint, lit] {
                part.frame = body
                part.cornerRadius = radius
            }
            let circle = CGMutablePath()   // from the top, clockwise
            circle.addArc(
                center: middle, radius: max(radius - Self.ringIn, 0), startAngle: .pi / 2, endAngle: -1.5 * .pi,
                clockwise: true)
            for part in [track, ring] {
                part.path = circle
                part.opacity = Float(comes * (1 - stand.label))
            }
            ring.strokeEnd = shown.share
            disc.shadowPath = CGPath(
                roundedRect: disc.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
            for part in [disc, tint] { part.opacity = Float(comes) }
            lit.opacity = Float(comes * stand.label)
        }
        let across = Metrics.appIcon * mix(1, 1.12, grown)
        icon.frame = NSRect(x: middle.x - across / 2, y: middle.y - across / 2, width: across, height: across)
        name.frame = NSRect(
            x: isLeft ? middle.x + Self.nameAt : middle.x - Self.nameAt - words, y: (middle.y - tall / 2).rounded(),
            width: words, height: tall)
        name.alphaValue = stand.label
        icon.contentTintColor = stand.label > 0.5 ? .cardGround : .labelColor   // a symbol, on the ground it has then
    }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {
        let floats = NSShadow.floating
        CATransaction.still {
            disc.backgroundColor = NSColor.cardGround.cgColor
            (disc.borderColor, disc.borderWidth) = (NSColor.separatorColor.cgColor, Metrics.hairline)
            (disc.shadowColor, disc.shadowOpacity) = (floats.shadowColor?.cgColor, 1)
            (disc.shadowRadius, disc.shadowOffset) = (floats.shadowBlurRadius / 2, floats.shadowOffset)
            tint.backgroundColor = NSColor.fillRest.cgColor   // apart from the chat's own ground
            lit.backgroundColor = NSColor.inkGround.cgColor
            track.strokeColor = NSColor.fillSelected.cgColor
            ring.strokeColor = NSColor.inkGround.cgColor
        }
    }
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

private func mix(_ a: CGFloat, _ b: CGFloat, _ part: CGFloat) -> CGFloat { a + (b - a) * part }

extension Workbench {
    /// Whether a page alone in the main window hides the user's agent, or Agents Overview, whose tab stands at its
    /// edge.
    package var canGoToAgent: Bool { screenAtEdge != nil || agentAtEdge != nil }
    /// Two fingers pull that tab's logo out by so much. nil: they let go.
    package func pullAgent(by travel: CGFloat?) {
        guard let tab = window?.agentTab else { return }
        if let travel { tab.pull(by: travel) } else { tab.sign.letGo() }
    }
    /// Two fingers on their way back a page pull it out, with so much of its ring. Whether letting go now goes there.
    package func fillAgent(_ share: CGFloat) -> Bool {
        pullAgent(by: share * PullSign.Stand.enough)
        return window?.agentTab.sign.isReady == true
    }
    /// Goes back to it from the start of a page's tab.
    package func goToAgent() {
        if screenAtEdge != nil {
            showChats()
            focusChats()
        } else if let agentAtEdge {
            focus(session: agentAtEdge.id)
        }
    }
}
