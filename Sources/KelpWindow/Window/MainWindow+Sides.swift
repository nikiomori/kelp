import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI
import TerminalKit

/// The window's side columns: auto-hide, a peek from the edge, a pin, and the slide that opens and closes them.
extension MainWindowController {
    /// Fades a window bar's button out or in with the panels moving beside it, instead of in a single frame. It goes
    /// as the floater it rides on does: in about two thirds of the time it took to come.
    func fade(_ button: NSView, hidden: Bool) {
        if !hidden { button.isHidden = false }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(hidden ? Motion.fast : Motion.base)
            ctx.timingFunction = CAMediaTimingFunction(name: hidden ? .easeIn : .easeOut)
            button.animator().alphaValue = hidden ? 0 : 1
        } completionHandler: {
            MainActor.assumeIsolated { if button.alphaValue == 0 { button.isHidden = true } }   // AppKit calls on main
        }
    }

    /// The inspector is about the project on screen, so a screen that belongs to none (Agents Overview) goes without it
    /// and its button. This isn't saved, and it comes back with the workspace. Beside a web page it stays: the pages'
    /// tabs are in it.
    func followScreen(_ app: AppModel) {
        track(owner: self) {
            !app.workbench.inPlace && app.workbench.page.map { app.extensions.ownScreen($0) != nil } ?? false
        } changed: { [weak self] in
            self?.setOwnScreen($0)
        }
    }

    /// A click on the open panel's icon closes the panel, and its column narrows to the icons, in one step: what is
    /// beside it is laid out anew once. An inspector away at the window's edge comes in whole, so its column folds or
    /// opens on the way back (`place`, `land`), and one on its way to the edge goes as it is.
    func followIcons(_ app: AppModel) {
        track(owner: self) {
            Values(app.workbench.iconsAlone, app.themes.chromeText)   // the icons' column grows with the text
        } changed: { [weak self] _ in
            self?.followWall()
        }
    }
    func foldInspector() {
        let alone = app.workbench.iconsAlone
        if !inspector.isOver { inspector.isClosed = alone }
        right.fold(to: alone ? InspectorController.iconColumn : nil)
    }
    func setOwnScreen(_ on: Bool) {
        guard on != onOwnScreen else { return }
        onOwnScreen = on
        if on {
            if peeking === right { endPeek() }
            inspectorWaits = inFocusMode ? !right.closedBefore : !right.item.isCollapsed
            if inFocusMode { right.closedBefore = true } else { slide([(right, true)]) }
        } else if inspectorWaits {
            inspectorWaits = false
            if inFocusMode { right.closedBefore = false } else { slide([(right, false)]) }
        }
        right.edge.isHidden = on || !hides(right)
        fade(inspectorToggle, hidden: on || inFocusMode)
    }

    /// Over a screen of its own, which has no inspector, the workspace behind it comes back with the panel.
    func showInspector(panel: String, keys: Bool = false) {
        if onOwnScreen, let id = app.workbench.mainWorkspaceId {
            app.workbench.show(workspace: id)
            setOwnScreen(false)
        }
        if right.item.isCollapsed, peeking !== right {
            if hides(right) { peek(right) } else { toggleInspectorPanel() }
        }
        inspector.show(panel: panel, keys: keys)
    }

    func setAutoHide(_ side: Side, _ on: Bool) {
        guard on != side.autoHide else { return }   // so the first read, before loading, keeps the saved layout
        side.autoHide = on
        followLights()   // the lights and the toggle move with the column, from its first frame
        if inFocusMode { side.closedBefore = on }
        if peeking === side { endPeek(animated: false) }
        guard !inFocusMode else { return place() }
        if on {
            floatWidths()
            // As in focus mode, the column closes over the panel first.
            slide([(side, true)]) { [weak self] in self?.place() }
        } else {
            land([(side, false)])
        }
        if side === right { UserDefaults.standard.set(on, forKey: "inspector.collapsed") }
    }
    /// Opens or closes columns together as a floater slides, and at once under Reduce Motion. The terminals beside
    /// them take their new size once, as the columns start (`EditorHost.holdWidth`), because a program in one would
    /// redraw for every width on the way.
    /// `then` runs once the columns stand, or at once when nothing moves.
    func slide(_ columns: Moves, then: (@MainActor () -> Void)? = nil) {
        let moves = columns.filter { $0.side.item.isCollapsed != $0.collapsed }
        guard !moves.isEmpty else {
            then?()
            return
        }
        // Close the sidebar's hover card, because its row is going, and with it the pointer's way out.
        if moves.contains(where: { $0.side === left && $0.collapsed }) {
            for list in [sidebar, sidebar.chats].compactMap({ $0 }) { list.card.close() }
        }
        followWall(after: moves)
        guard !Motion.reduced else {
            moves.forEach { $0.side.item.isCollapsed = $0.collapsed }
            then?()
            return followWall()
        }
        slideTurn += 1
        isSliding = true
        let turn = slideTurn
        // A column opens as wide as it last stood open (or as its floater), set first, because the split would reopen
        // it at whatever width it last had, and the editor area's width below must be the one it ends at.
        for move in moves where !move.collapsed && (move.side.column.frame.width <= 0 || move.side.folded != nil) {
            move.side.column.setFrameSize(NSSize(width: move.side.wide, height: 0))
        }
        moves.forEach { $0.side.holdWidth(closing: $0.collapsed) }
        // What's shown travels with the edge that moves, as a page's content does when its sidebar opens, and the far
        // side takes the new width once the columns stand. When it stood still while the column came over it, the
        // column covered its first tabs and they all jumped over at the end. With both moving, it travels with the
        // left.
        editors.holdWidth(trailing: !moves.contains { $0.side === left }, by: chatsChange)
        // Its terminals take that width now, laid out while their size is held and then given it in one step, which
        // doesn't show the "120 × 40" badge that a resize by hand does.
        GhosttyTerminalView.holdSize(true)
        window?.contentView?.layoutSubtreeIfNeeded()
        GhosttyTerminalView.holdSize(false)
        // Columns that only close leave as panels do: sooner, speeding away.
        // Columns that open move as a fold does: at once, settling slowly, long enough to follow (as a page's sidebar
        // opens in about 300 ms).
        let leaving = moves.allSatisfy(\.collapsed)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = leaving ? Motion.fast : Motion.fold
            ctx.timingFunction = leaving ? CAMediaTimingFunction(name: .easeIn) : Motion.soft
            moves.forEach { $0.side.item.animator().isCollapsed = $0.collapsed }
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {   // AppKit runs the completion handler on the main thread
                self?.stand(after: turn)
                then?()
            }
        }
    }
    /// The columns stand. A slide that another one cut short leaves the widths to the last one.
    private func stand(after turn: Int) {
        guard turn == slideTurn else { return }
        isSliding = false
        editors.letWidthGo()
        sides.forEach { $0.letWidthGo() }
        window?.contentView?.layoutSubtreeIfNeeded()
        followWall()   // an icon may have been clicked meanwhile
    }

    func hides(_ side: Side) -> Bool { inFocusMode || side.autoHide }

    /// Puts each panel where it belongs now: in its column, or in its floater while it hides. A panel leaving its open
    /// column for the floater keeps its width there.
    /// A floater is as wide as its column was, so the width is read while the column is still open.
    func floatWidths() {
        for side in sides where !side.item.isCollapsed && side.folded == nil {
            let wide = side.column.frame.width
            if wide >= side.widths.least { side.floater.width = wide }
        }
    }
    func place() {
        for side in sides {
            let hide = hides(side), floating = side.floater, column = side.column, panel = side.panel
            side.edge.isHidden = !hide || side === right && onOwnScreen
            if hide, panel.superview !== floating.box {
                if !side.item.isCollapsed, side.folded == nil, column.frame.width >= side.widths.least {
                    floating.width = column.frame.width
                }
                floating.box.pin(panel)
                if side === right { inspector.isClosed = false }
            } else if !hide, panel.superview !== side.home {
                side.home.pin(panel)
            }
        }
        // The sidebar's cards run to the column's edge, and the gap before the editor card is their margin there. In
        // the floater that edge is the floater's border, so a margin goes inside it: the sidebar's as wide as the
        // cards stand from the left (8), for the scroller's knob to run in, the inspector's as its other sides (6).
        sidebar.gutter = hides(left) ? Metrics.gapWide : 0
        inspector.gutter = hides(right) ? Card.gap : 0
        if !hides(right) { foldInspector() }
        followLights()
        followWall()
    }

    /// A sidebar put away takes the traffic lights with it, as Dia's does (decision 109): they come back on it while
    /// it slides in at the edge, and with it in its column. Its toggle stays, at the window's edge where the lights
    /// stood; the toggle and the workspace's name move with the column (`toggleFloor`), never while it slides in.
    func followLights() {
        let away = hides(left)
        let floor = away ? lightsStart : lightsEnd + 12
        if toggleFloor?.animator().constant != floor {
            NSAnimationContext.runAnimationGroup { ctx in   // with the column, as `slide` moves it
                ctx.duration = Motion.duration(away ? Motion.fast : Motion.fold)
                ctx.timingFunction = away ? CAMediaTimingFunction(name: .easeIn) : Motion.soft
                toggleFloor?.animator().constant = floor
                pillFloor?.animator().constant = floor
            }
        }
        placeLights()
        let shown = !away || peeking === left
        for view in lights where view.isHidden == shown && !Floater.carries(view) {
            fade(view, hidden: !shown)
        }
    }
    /// While the sidebar is away, its floater stands its inset in from the window's corner, and the traffic lights it
    /// carries sit as far in, so they sit in its corner as they sit in a window's. AppKit lays the buttons out again
    /// now and then (a resize, the window becoming key), and each time they move in again (`watchLights`).
    func placeLights() {
        let shift = hides(left) ? left.floater.inset : 0
        for button in lights {
            let id = ObjectIdentifier(button), now = button.frame.origin
            let home = lightPlaces[id].flatMap { $0.at == now ? $0.home : nil } ?? now
            let down = button.superview?.isFlipped == true ? shift : -shift
            let at = NSPoint(x: home.x + shift, y: home.y + down)
            lightPlaces[id] = (home, at)
            if now != at { button.setFrameOrigin(at) }
        }
    }
    func watchLights() {
        for button in lights {
            button.postsFrameChangedNotifications = true
            lightWatches.append(
                NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification, object: button, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.placeLights() }   // queue: .main
                })
        }
    }
    /// The traffic lights. A peeking sidebar carries them in and out at its top, as Arc's does.
    var lights: [NSView] {
        [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window?.standardWindowButton($0) }
    }

    func peek(_ side: Side) {
        let isList = side === left && dock.isAside, isPanel = side === right && panelComesOver
        guard hides(side) || isList || isPanel, peeking !== side else { return }
        endPeek()
        peeking = side
        peekedAt = Date()
        peekReached = false
        if isList {
            slideList(out: false)
        } else if isPanel {
            panelOver.come(from: right.home, width: right.unfolded)
        } else {
            side.floater.slide(in: true, carrying: side === left ? lights : [])
        }
        followLights()
        window?.acceptsMouseMovedEvents = true
        let inside = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            if let self, event.window === window { pointerMoved(to: event.locationInWindow) }
            return event
        }
        let outside = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated {   // AppKit hands a monitor its events on the main thread
                (self?.window?.convertPoint(fromScreen: NSEvent.mouseLocation)).map { self?.pointerMoved(to: $0) }
            }
        }
        peekWatches = [inside, outside].compactMap { $0 }
    }
    /// The pointer is at `place` in the window, or outside it.
    func pointerMoved(to place: NSPoint) {
        guard let side = peeking, let root = window?.contentView else { return }
        let point = root.convert(place, from: nil)
        // A card the panel opened (a commit's, an agent's) hangs beside it in a window of its own: the way to it and
        // the card itself count as the panel, or the panel went, and the card with it, as the pointer set off for it.
        let cards = (window?.childWindows ?? []).filter(\.isVisible).compactMap { child in
            window.map { root.convert($0.convertFromScreen(child.frame), from: nil) }
        }
        // A step past the window's side is still on the way to it.
        let past = root.bounds.contains(point) ? 0 : 5 * Metrics.gapWide
        let over = side === left ? dock.isAside ? dock.frame : nil : panelOver.isUp ? panelOver.frame : nil
        let panel = (over ?? side.floater.frame).insetBy(dx: -past, dy: 0)
        if Self.overPeek(point, panel: panel, edge: side.edge.frame, cards: cards) || sidebar.isNaming {
            peekReached = true
            return
        }
        // Don't end the peek while the panel slides in, because it isn't where the pointer is headed yet.
        if peekReached, Date().timeIntervalSince(peekedAt) > 0.4 { endPeek() }
    }
    /// Whether `point` is over a peeking panel, which counts anywhere from the window's edge through the panel. The
    /// panel stands 6 pt in from the edge, past the 4 pt strip, and a slow move across that gap closed it under the
    /// pointer.
    /// A card beside the panel counts too, with a margin for the step between them.
    static func overPeek(_ point: NSPoint, panel: NSRect, edge: NSRect, cards: [NSRect] = []) -> Bool {
        panel.union(edge).contains(point)
            || cards.contains { $0.insetBy(dx: -2 * Metrics.gapWide, dy: -2 * Metrics.gapWide).contains(point) }
    }
    /// Nothing watches the pointer for a peeking panel from then on.
    func stopWatching() {
        peekWatches.forEach(NSEvent.removeMonitor)
        peekWatches = []
    }
    /// Closes the peeking panel. When the panels change for good (focus mode, auto-hide switched) it goes at once,
    /// not `animated`.
    func endPeek(animated: Bool = true) {
        stopWatching()
        guard let side = peeking else { return }
        peeking = nil
        if side === left, dock.isAside { return slideList(out: true, animated: animated) }
        if side === right, panelOver.isUp { return panelOver.go(animated: animated) }
        side.floater.slide(in: false, animated: animated, carrying: side === left && hides(left) ? lights : [])
        followLights()
    }
    func togglePeek(_ side: Side) {
        if peeking === side { endPeek() } else { peek(side) }
    }
    /// Opens columns for panels that no longer hide. A panel out of sight goes into its column at once and rides in
    /// with it at its width, the editor area moving over with the column's edge: one motion, as a page's sidebar
    /// opens. When it came in on its floater's spring over a column opening on another curve, and then jumped from the
    /// floater (inset, border, shadow) into the column, the two motions and the jump read as lag. Moving the panel
    /// takes the main thread some 40 ms before the motion starts. A panel peeking stays in its floater over the opening
    /// column, and goes into the column once the column stands.
    func land(_ columns: Moves) {
        for (side, collapsed) in columns where !collapsed && !hides(side) {
            guard side.panel.superview === side.floater.box else { continue }
            // The column opens as wide as the floater, because the split would reopen a collapsed column at the width
            // it last had.
            if side.item.isCollapsed { side.column.setFrameSize(NSSize(width: side.floater.width, height: 0)) }
            if peeking === side {   // the panel stays where it is, and nothing watches the pointer for it any more
                stopWatching()
                peeking = nil
            } else {
                side.openWidth = side.floater.width
                side.home.pin(side.panel)
                if side === left {
                    sidebar.gutter = 0
                } else {
                    inspector.gutter = 0
                    foldInspector()
                }
            }
        }
        slide(columns) { [weak self] in
            guard let self else { return }
            for side in sides where !hides(side) {
                side.floater.slide(in: false, animated: false)
            }
            place()
        }
    }
}
