// Where the agent strip stands. It can be dropped in a corner or tucked behind the side of a screen, and it is put on
// the right screen.
import AppKit
import Core
import DesignKit
import KelpKit

extension AgentStrip {
    /// Places the strip when the user lets go of a drag. A strip thrown fast (`going`) flies as far as it can that way.
    /// Otherwise it goes to the nearest corner of its screen, or behind the side it was dragged past. An open card
    /// closes.
    func dropped(going velocity: CGVector = .zero) {
        guard let panel, let screen = Self.screen(under: panel.frame) else { return }
        let frame = panel.frame, area = screen.visibleFrame
        let nearest = StripModel.corner(nearest: frame, in: area)
        if let way = StripModel.thrown(velocity), fling(way, from: nearest, edge: nil, on: screen) { return }
        if let edge = StripModel.edge(dropped: frame, in: area, from: place?.edge), Self.outer(edge, of: screen) {
            moved(to: Self.place(behind: edge, of: screen, at: frame))
            return
        }
        moved(to: Self.place(nearest, of: screen))
    }

    /// Moves the strip after a two-finger swipe over it, as far as it can go that way. A swipe toward a side from that
    /// side's corner tucks the strip behind the side, and a swipe away brings it out again.
    func swipe(_ way: StripWay) {
        guard let panel, let screen = Self.screen(under: panel.frame) else { return }
        let high = panel.frame.midY > screen.visibleFrame.midY
        let corner =
            place?.edge.map { $0 == .left ? (high ? .topLeft : .bottomLeft) : (high ? .topRight : .bottomRight) }
            ?? self.corner
        fling(way, from: corner, edge: place?.edge, on: screen)
    }

    /// Moves the strip where `way` sends it from `corner`, or from behind `edge`. Returns false when there's nowhere
    /// further to go that way.
    @discardableResult
    private func fling(_ way: StripWay, from corner: StripCorner, edge: StripEdge?, on screen: NSScreen) -> Bool {
        guard let panel else { return false }
        switch StripModel.flung(from: corner, edge: edge, way) {
        case .corner(let to): moved(to: Self.place(to, of: screen))
        case .edge(let side) where Self.outer(side, of: screen):
            moved(to: Self.place(behind: side, of: screen, at: panel.frame.offsetBy(dx: 0, dy: self.side.drop)))
        case .edge, nil: return false
        }
        return true
    }

    /// Returns the place at a corner of that screen. The bottom of the main screen is where the strip starts, so that
    /// place is nil and isn't saved.
    private static func place(_ corner: StripCorner, of screen: NSScreen) -> StripPlace? {
        corner == .bottom && screen == NSScreen.main ? nil : StripPlace(corner: corner, display: number(of: screen))
    }

    /// Tucks the strip, from the menu, behind the nearer side of its screen at the height where it stands.
    func tuck() {
        if let behind = tucked() { moved(to: behind) }
    }

    /// Returns the place behind the nearer side of the strip's screen, at the strip's height. When another screen
    /// stands past that side, the place is behind the other side.
    func tucked() -> StripPlace? {
        guard let panel, let screen = Self.screen(under: panel.frame) else { return nil }
        let area = screen.visibleFrame
        let nearer: StripEdge = panel.frame.midX > area.midX ? .right : .left
        guard let edge = [nearer, nearer == .right ? .left : .right].first(where: { Self.outer($0, of: screen) }) else {
            return nil
        }
        return Self.place(behind: edge, of: screen, at: panel.frame.offsetBy(dx: 0, dy: side.drop))
    }

    /// Called when macOS says that the screens changed. It says so for a display's brightness too, over and over while
    /// that moves, and only a screen's place and size move the strip.
    func screensChanged() {
        let now = NSScreen.screens.flatMap { [$0.frame, $0.visibleFrame] }
        guard now != screens else { return }
        screens = now
        refresh()
    }

    /// Called when a call begins or ends (`CallWatch`). During the call the strip moves out of the way behind the
    /// nearer side, and after it the strip goes back where it stood. This move isn't saved, so the place the user chose
    /// stays theirs, and a place they choose during the call wins.
    func call(_ on: Bool) {
        if on, !placedInCall, place?.edge == nil, beforeCall == nil, let behind = tucked() {
            beforeCall = .some(place)
            put(behind)
        } else if !on {
            placedInCall = false
            if let was = beforeCall {
                beforeCall = nil
                put(was)
            }
        }
    }

    private func put(_ place: StripPlace?) {
        self.place = place
        closeCard()
        tip?.hide()
        (row.pointerOn, side.view.pointerOn) = (false, false)
        if let edge = place?.edge { side.reset(at: edge) }
        goes()
    }

    /// Moves the strip to its new place with a spring, even while the pointer is on it. (`refresh` keeps the tiles
    /// still under the pointer, and a dragged strip is always under it.) So a strip let go half past a side isn't left
    /// there, but springs back to where it's whole.
    private func goes() {
        springs = true
        defer { springs = false }
        refresh()
        if springs, isShowing { put(appearing: false) }
    }

    /// Returns the place behind `edge` at the height where the strip stands. Its corner is the bottom corner on that
    /// side.
    private static func place(behind edge: StripEdge, of screen: NSScreen, at frame: NSRect) -> StripPlace {
        StripPlace(
            corner: edge == .right ? .bottomRight : .bottomLeft, display: number(of: screen), edge: edge,
            y: frame.minY - screen.visibleFrame.minY)
    }

    /// Returns the screen that most of the frame is on, because a window pushed past an edge has no `screen` of its
    /// own.
    private static func screen(under frame: NSRect) -> NSScreen? {
        NSScreen.screens.max { $0.frame.intersection(frame).width < $1.frame.intersection(frame).width }
            ?? NSScreen.main
    }

    private static func outer(_ edge: StripEdge, of screen: NSScreen) -> Bool {
        StripModel.outer(edge, of: screen.frame, among: NSScreen.screens.filter { $0 != screen }.map(\.frame))
    }

    func moved(to place: StripPlace?) {
        beforeCall = nil
        placedInCall = calls.inCall
        StripPlace.save(place)
        put(place)
    }

    private static func number(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Returns the screen the strip was put on. Otherwise, when the strip comes up, it is the screen the pointer is on,
    /// because that is the one being looked at and the Dock's screen can't be told.
    private func screen(appearing: Bool, of panel: NSPanel) -> NSScreen? {
        if let display = place?.display, let put = NSScreen.screens.first(where: { Self.number(of: $0) == display }) {
            return put
        }
        let mouse = NSEvent.mouseLocation
        return (appearing ? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } : panel.screen)
            ?? NSScreen.main
    }

    /// Puts the strip where it belongs. Behind an edge it takes `duration` to get there.
    func put(appearing: Bool, over duration: TimeInterval = Motion.fold) {
        let window = panel ?? makePanel()
        let content = place?.edge == nil ? rowGround : side.ground
        if window.contentView !== content { window.contentView = content }
        guard let area = screen(appearing: appearing, of: window)?.visibleFrame else { return }
        if let edge = place?.edge {
            let y = place?.y ?? 0
            var frame = StripModel.tucked(side.out, in: area, edge: edge, y: y)
            // Touched, it grows round where it rests, at the top of the screen too: it never leaves the pointer.
            frame.origin.y = StripModel.tucked(side.size, in: area, edge: edge, y: y).minY - side.drop
            return put(frame, window, appearing, edge, over: duration)
        }
        let size = NSSize(width: width(of: content), height: StripButton.stripHeight)
        let frame = StripModel.frame(size, in: area, at: corner)
        guard animates else {   // jump to where it ends, with no animation
            window.setFrame(frame, display: true)
            window.alphaValue = 1
            if appearing { window.orderFrontRegardless() }
            return
        }
        guard appearing else {
            // It stands there or is on its way, so there's no animation to run. The animator says where it is going:
            // the window itself reads as before until the screen refreshes, which it doesn't while the lid is closed.
            guard window.animator().frame != frame || window.animator().alphaValue != 1 else { return }
            let past = springs && !Motion.reduced ? StripModel.past(frame, from: window.frame) : frame
            springs = false
            moves += 1
            let move = moves
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = Motion.duration(Motion.appear)
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window.animator().setFrame(past, display: true)
                    window.animator().alphaValue = 1
                },
                completionHandler: past == frame
                    ? nil
                    : { @Sendable [weak self] in
                        // AppKit ends its animations on the main thread
                        MainActor.assumeIsolated { self?.springBack(to: frame, after: move) }
                    })
            return
        }
        window.slideIn(to: frame, by: CGVector(dx: 0, dy: Motion.reduced ? 0 : corner.isTop ? 8 : -8))
    }

    /// Sends a strip behind `edge` to `frame`, growing out of the edge or going back into it.
    private func put(
        _ frame: NSRect, _ window: StripPanel, _ appearing: Bool, _ edge: StripEdge, over duration: TimeInterval
    ) {
        guard side.goal != frame || appearing || window.animator().alphaValue != 1 else { return }
        side.goal = frame
        springs = false
        moves += 1
        guard animates else {   // jump to where it ends, with no animation
            window.setFrame(frame, display: true)
            window.alphaValue = 1
            if appearing { window.orderFrontRegardless() }
            return
        }
        if appearing {
            let from = Motion.reduced ? 0 : (edge == .right ? 1 : -1) * StripModel.sliver
            return window.slideIn(to: frame, by: CGVector(dx: from, dy: 0))
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(duration)
            context.timingFunction = Motion.soft
            window.animator().setFrame(frame, display: true)
            if window.animator().alphaValue != 1 { window.animator().alphaValue = 1 }   // it was fading out
        } completionHandler: {
            MainActor.assumeIsolated { window.invalidateShadow() }   // AppKit runs it on the main thread
        }
    }

    /// What the strip's width depends on: its tiles, the open one and the text size.
    struct Measured: Equatable {
        let items: [StripItem], opened: String?, scale: CGFloat
    }

    /// Returns the row's width, measured once for each look of the row, because the panel's `fittingSize` is a whole
    /// Auto Layout pass (about 100 ms, seen when Kelp came to the front). The width isn't kept while the row waits
    /// under the pointer (`deferred`), because the row shows older tiles then.
    private func width(of content: NSView) -> CGFloat {
        let key = Measured(items: state.items, opened: laidOut, scale: TextSize.scale)
        if !deferred, let measured, measured.key == key { return measured.width }
        measures += 1
        content.layoutSubtreeIfNeeded()
        let width = content.fittingSize.width
        measured = deferred ? nil : (key, width)
        return width
    }

    /// Springs the strip back from a little past its place, unless it was sent somewhere else since.
    private func springBack(to frame: NSRect, after move: Int) {
        guard move == moves, let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(Motion.fast)
            context.timingFunction = Motion.soft   // carries on the way out's ease: eased in, it stopped and restarted
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func makePanel() -> StripPanel {
        row.spacing = 2
        let around: CGFloat = 4
        row.edgeInsets = NSEdgeInsets(top: around, left: around, bottom: around, right: around)
        row.onHover = { [weak self] on in self?.hoverStrip(on) }
        side.view.onHover = { [weak self] on in self?.pointerSide(on) }
        side.view.onClick = { [weak self] in self?.clickSide() }
        side.view.onMenu = { [weak self] in self?.shownItem.flatMap { self?.menu(for: $0) } }
        for view in [row, side.view] { view.onSwipe = { [weak self] way in self?.swipe(way) } }
        let made = StripPanel.floating(NSView(), radius: 0, fullScreen: state.fullScreen)
        made.allowsToolTipsWhenApplicationIsInactive = true   // the names of the projects over a card
        made.onDropped = { [weak self] velocity in self?.dropped(going: velocity) }
        made.onCancel = { [weak self] in if self?.side.opened == true { self?.fold() } }
        made.onResign = { [weak self] in
            if self?.side.opened == true { self?.hoverSide(self?.side.view.pointerOn == true) }
        }
        panel = made
        return made
    }
}
