import AppKit
import Core
import DesignKit
import KelpKit

/// A panel that takes clicks and a typed reply without taking focus from the active app. It stays up while Kelp is
/// behind other apps, shows on every Space, and sits at a level below the Dock.
final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { !yields }
    /// Set while the panel gives the keyboard back (`yieldKeys`), so AppKit doesn't hand it straight back.
    private var yields = false
    /// Called when the keyboard goes elsewhere, as on a click in another app.
    var onResign: (() -> Void)?

    override func resignKey() {
        super.resignKey()
        onResign?()
    }

    /// Gives the keyboard back to the app in front with the panel left up. AppKit returns it only as a key panel goes
    /// off the screen, so an empty one takes it from this and goes.
    func yieldKeys() {
        guard isKeyWindow else { return }
        yields = true
        defer { yields = false }
        let other = StripPanel.floating(NSView(), radius: 0, fullScreen: true)
        other.alphaValue = 0
        other.makeKeyAndOrderFront(nil)
        other.orderOut(nil)
    }

    /// Called when the user drags the panel and lets go, with how fast it was going then. The speed is in points a
    /// second, with up positive, and zero if the hand stopped first.
    var onDropped: ((CGVector) -> Void)?
    /// Called on ⎋ while the panel has the keyboard focus, as a card does.
    var onCancel: (() -> Void)?
    /// How far a hand trembles during a click. A move shorter than this is still a click.
    private static let dragFrom: CGFloat = 4

    /// Moves the panel with the pointer until the button is let go. Returns whether it moved, because if it didn't,
    /// this was a click.
    func drag(from down: NSEvent) -> Bool {
        let start = frame.origin, from = Self.onScreen(down)
        var moved = false, recent: [(at: CGPoint, time: TimeInterval)] = []
        while let event = nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let at = Self.onScreen(event), dx = at.x - from.x, dy = at.y - from.y
            recent = (recent + [(at, event.timestamp)]).filter { event.timestamp - $0.time < Self.recent }
            guard event.type == .leftMouseDragged else { break }
            moved = moved || hypot(dx, dy) >= Self.dragFrom
            if moved { setFrameOrigin(NSPoint(x: start.x + dx, y: start.y - dy)) }
        }
        if moved { onDropped?(Self.velocity(recent)) }
        return moved
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    /// How far back from the release the pointer's moves count toward its speed. The last of those moves is the
    /// release itself.
    private static let recent: TimeInterval = 0.1

    /// Returns the speed in points a second, with up positive, because the events' own y goes down.
    private static func velocity(_ moves: [(at: CGPoint, time: TimeInterval)]) -> CGVector {
        guard let first = moves.first, let last = moves.last, last.time > first.time else { return .zero }
        let seconds = last.time - first.time
        return CGVector(dx: (last.at.x - first.at.x) / seconds, dy: (first.at.y - last.at.y) / seconds)
    }

    /// Returns where the event happened in screen coordinates, read from the event itself, because `locationInWindow`
    /// shifts as the window follows the pointer.
    private static func onScreen(_ event: NSEvent) -> CGPoint { event.cgEvent?.location ?? .zero }

    static func floating(_ content: NSView, radius: CGFloat, fullScreen: Bool) -> StripPanel {
        let panel = StripPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.apply(fullScreen: fullScreen)
        panel.contentView = FloatingCard.ground(content, radius: radius)
        return panel
    }

    /// Readies a panel that takes the keyboard focus, as a card does. A borderless key window is drawn square, with its
    /// shadow and rim at the corners past the rounded ground. A titled window with a clear, empty title bar is rounded
    /// as windows are.
    func takesKeys() {
        styleMask.insert([.titled, .fullSizeContentView])
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovable = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
    }

    /// Sets whether the panel shows over full-screen apps. When off, it stays out of a full-screen app's Space, as
    /// during a talk or a film.
    func apply(fullScreen: Bool) {
        collectionBehavior = [
            .canJoinAllSpaces, fullScreen ? .fullScreenAuxiliary : .fullScreenNone, .stationary, .ignoresCycle
        ]
    }

    /// Shows the panel at `frame`. It starts offset by `by` and slides into place while it fades in.
    func slideIn(to frame: NSRect, by: CGVector) {
        setFrame(frame.offsetBy(dx: by.dx, dy: by.dy), display: false)
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(Motion.appear)
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(frame, display: true)
            animator().alphaValue = 1
        }
    }

    /// Beside a chat's row or name at the side of Kelp's window: their tops in line, and all of it inside the window.
    static func frame(_ size: NSSize, beside icon: NSRect, in window: NSRect) -> NSRect {
        let room = window.insetBy(dx: Metrics.gapWide, dy: Metrics.gapWide)
        return NSRect(
            x: min(icon.maxX + Metrics.gapWide, room.maxX - size.width),
            y: max(min(icon.maxY, room.maxY) - size.height, room.minY), width: size.width, height: size.height)
    }
    /// Where it stands, or is on its way to.
    private var stands = NSRect.zero
    func isGoing(to frame: NSRect) -> Bool { stands == frame }
    func stand(beside icon: NSRect, over window: NSWindow?) {
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]   // it stays with the window, not over a film
        contentView?.layoutSubtreeIfNeeded()
        stands = Self.frame(contentView?.fittingSize ?? .zero, beside: icon, in: window?.frame ?? icon)
        slideIn(to: stands, by: CGVector(dx: Motion.reduced ? 0 : -Metrics.gapWide, dy: 0))
        window?.addChildWindow(self, ordered: .above)
    }
    func go(to frame: NSRect) {
        stands = frame
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(Motion.fast)
            animator().setFrame(frame, display: true)
        }
    }

    /// Fades the panel out and then takes it off the screen, unless `back` says it was shown again meanwhile.
    func fadeOut(unless back: @escaping @MainActor () -> Bool = { false }) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(Motion.fast)
            animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { if !back() { self.orderOut(nil) } }   // AppKit runs it on the main thread
        }
    }
}

/// The strip's own background: between its tiles, or all of a strip behind an edge (`StripSide`). A drag on it moves
/// the strip too, and a click on it has its own action (`onClick`).
final class StripRow: NSStackView {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onMenu: (() -> NSMenu?)?
    /// Called when two fingers swipe over the strip on a trackpad.
    var onSwipe: ((StripWay) -> Void)?
    private var swept = CGVector.zero, flung = false
    /// Whether the pointer is on the strip, its tiles included.
    var pointerOn = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        trackPointer(.activeAlways)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        if (window as? StripPanel)?.drag(from: event) == false { onClick?() }
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    /// Adds up a trackpad's scroll over the strip while the fingers move, and sends a swipe once per gesture, as soon
    /// as the scroll is far enough. A scroll over a tile is passed up to here. The coasting after a gesture isn't a
    /// swipe, and neither are a mouse wheel's clicks.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            swept = .zero
            flung = false
        }
        guard !flung else { return }
        swept.dx += event.scrollingDeltaX
        swept.dy += event.scrollingDeltaY
        guard let way = StripModel.swipe(dx: swept.dx, dy: swept.dy, natural: event.isDirectionInvertedFromDevice)
        else {
            return
        }
        flung = true
        onSwipe?(way)
    }
    /// While Kelp is behind other apps, a click reaches only a view that takes a first click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return onClick != nil
    }
}

/// A workspace on the strip. It shows the project's tile with the agent's state in the corner, and, when opened into
/// a pill, what the agent asks.
final class StripButton: PointerControl {
    static let stripHeight: CGFloat = 40
    private static let height: CGFloat = 32, tile: CGFloat = 24, markInset: CGFloat = 2, wordsWidth: CGFloat = 240

    var onMenu: (() -> NSMenu)?
    private let icon = NSImageView(), mark = StatusMark(.row), label = NSTextField(labelWithString: "")
    /// The CI mark of the agent's branch, in a bite out of the tile's top right corner.
    private var ciMark: NSView?, ciShown: String?
    private let glow = EdgeGlow(radius: StripButton.height / 2, spread: 2, strength: 0.35)
    private var trailing: NSLayoutConstraint?
    private let bite = CAShapeLayer()
    /// The glow the tile's state calls for, kept while a flash shows another glow for a moment.
    private var calls: (color: NSColor?, breathing: Bool) = (nil, false)
    private var flashing: Timer?
    /// The item and open state the tile last showed.
    private var shown: (item: StripItem, open: Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        tracksAlways = true   // the tile reacts to the pointer while Kelp is behind other apps
        layer?.cornerRadius = Self.height / 2
        clipsToBounds = false   // a closed tile is a circle, and clipping to it would cut the mark in two
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        for part in [glow, icon, label, mark] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        notch(ci: false)
        let closed = trailingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4)
        trailing = closed
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height), closed,
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Self.tile),
            icon.heightAnchor.constraint(equalToConstant: Self.tile),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Metrics.gapWide),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: Self.wordsWidth),
            mark.centerXAnchor.constraint(equalTo: icon.trailingAnchor, constant: -Self.markInset),
            mark.centerYAnchor.constraint(equalTo: icon.bottomAnchor, constant: -Self.markInset)
        ])
        pin(glow)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Cuts a bite out of the tile's corner for the state mark, so the mark reads on the strip's ground in any theme
    /// without a disc of its own. With CI, a second bite out of the corner above holds the CI mark.
    private func notch(ci: Bool) {
        icon.wantsLayer = true
        icon.imageScaling = .scaleProportionallyUpOrDown   // a project's own icon can be a 16-pt favicon
        let side = Self.tile, around = Self.markInset + 6
        let square = CGRect(x: 0, y: 0, width: side, height: side), corner = Metrics.radiusSM
        let tile = CGPath(roundedRect: square, cornerWidth: corner, cornerHeight: corner, transform: nil)
        let round = CGRect(
            x: side - Self.markInset - around, y: Self.markInset - around, width: 2 * around, height: 2 * around)
        let hole = CGPath(ellipseIn: round, transform: nil)
        let above = CGPath(ellipseIn: round.offsetBy(dx: 0, dy: side - 2 * Self.markInset), transform: nil)
        bite.path = ci ? tile.subtracting(hole).subtracting(above) : tile.subtracting(hole)
        icon.layer?.mask = bite
    }

    func update(_ item: StripItem, open: Bool, app: AppModel) {
        if let repo = item.repo { ProjectIcon.show(repo, in: icon, app: app) }
        fillIcon()
        // Nothing changed for this tile. Swapping its constraint anyway would lay the strip out again for every agent's
        // news.
        guard shown?.item != item || shown?.open != open else { return }
        shown = (item, open)
        let status = StripModel.status(item.cell)
        // Every state has its mark in the tile's bite. The working state's mark is the spinning arc, so a strip of
        // working agents reads as work going on, not as a row of Dock icons. It draws the lead agent as every other
        // place does (`follow`): dots while it waits for its command, dashes for a guess, a pulse, a pie, a clock.
        mark.status = status
        if let lead = app.session(item.session) { mark.follow(lead) }
        if ciShown != item.ci?.key { show(ci: item.ci) }
        label.isHidden = !open
        trailing?.isActive = false
        trailing = trailingAnchor.constraint(
            equalTo: open ? label.trailingAnchor : icon.trailingAnchor, constant: open ? 12 : 4)
        trailing?.isActive = true
        label.attributedStringValue = open ? words(item) : NSAttributedString()
        let calling = open && item.cell <= .failed
        calls = (calling ? (item.cell == .asks ? .needsYou : .systemRed) : nil, calling && item.cell == .asks)
        if flashing == nil { glow.show(calls.color, breathing: calls.breathing) }
        restFill = calling ? .fillHover : nil
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(
            [item.name, status.words, open ? item.words : nil, item.ci?.tip].compactMap { $0 }.joined(separator: ", "))
    }

    /// The fill behind the icon keeps the tile's shape when a project's icon has a clear background. It is a layer's
    /// colour, which keeps the appearance it was set in, so it is set again at the moment the Mac goes light or dark.
    private func fillIcon() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            icon.layer?.backgroundColor = NSColor.fillHover.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        fillIcon()
    }

    /// Shows the branch's CI mark as the sidebar shows it, at 12 pt, drawn by the built-in that owns CI
    /// (`RowMark.view`).
    private func show(ci: RowMark?) {
        ciShown = ci?.key
        ciMark?.removeFromSuperview()
        ciMark = ci?.view?()
        notch(ci: ciMark != nil)
        guard let ciMark else { return }
        addSubview(ciMark)
        NSLayoutConstraint.activate([
            ciMark.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            ciMark.centerYAnchor.constraint(equalTo: icon.topAnchor, constant: Self.markInset)
        ])
    }

    private func words(_ item: StripItem) -> NSAttributedString {
        func text(_ string: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
            NSAttributedString(
                string: string,
                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: NSParagraphStyle.truncatingTail])
        }
        let title = NSMutableAttributedString(
            attributedString: text(item.name, .ui(TextSize.row), .labelColor))
        title.append(text("  " + StripModel.brief(item.words ?? ""), .ui(TextSize.row), item.cell.wordsColor))
        return title
    }

    /// Flashes the tile for news. Its glow lights up in the news's colour for a moment, as Needs You does, then goes
    /// back to its state's glow. Finished work lights up faintly, in the text's colour.
    func flash(_ cell: DockFace.Cell) {
        let color: NSColor = cell == .asks ? .needsYou : cell == .failed ? .systemRed : .labelColor
        flashing?.invalidate()
        glow.show(color, breathing: false, faint: cell == .done)
        flashing = Timer.scheduledTimer(withTimeInterval: Motion.flash, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {   // the main run loop's timer
                guard let self else { return }
                self.flashing = nil
                self.glow.show(self.calls.color, breathing: self.calls.breathing)
            }
        }
    }

    /// A tile is most of the strip, so a drag from a tile moves the strip. A press held still and let go is a click.
    override func mouseDown(with event: NSEvent) {
        guard let panel = window as? StripPanel else { return super.mouseDown(with: event) }
        fadeBackground(to: .fillSelected, held: true)
        pressDown()   // held, it dips as every control does
        let moved = panel.drag(from: event)
        pressUp()
        refreshPointer()
        guard !moved else { return }
        clicked()
    }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
    /// Kelp is behind other apps and stays there, so the first click counts as the click, and the tile reacts to the
    /// pointer while Kelp is inactive.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// The whole tile is the button. A click over its icon or words would otherwise go to those views, which don't take
    /// a first click, so with Kelp behind the click would be lost.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
}
