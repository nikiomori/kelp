// The main window's halves: which show, the wall between them, and what gives way beside it (the chats' list, the
// panels, the bars).
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import TerminalKit

extension MainWindowController {
    static let widestList: CGFloat = 400, widestPanel: CGFloat = 520
    /// How firmly the columns keep their width: a resized window widens what is between them, and what the title bar
    /// shows doesn't push them. A dragged divider does (`dragThatCannotResizeWindow`, 490).
    static let columnHold = NSLayoutConstraint.Priority(480)
    private static let sightKey = "window.sight", ownKey = "window.chats"

    typealias Moves = [(side: Side, collapsed: Bool)]
    /// The rules of the room in the window as it is, or as it will be after `moves`. A side put away takes none.
    private func rules(after moves: Moves = []) -> Wall {
        func column(_ side: Side, folded: CGFloat, isWanted: Bool) -> Wall.Column {
            let move = moves.first { $0.side === side }?.collapsed
            let isAside = side === right && halves.isAside && !onOwnScreen
            return move != false && (hides(side) || (move ?? side.item.isCollapsed) && !isAside)
                ? .init() : .init(whole: side.unfolded, folded: folded, isWanted: isWanted)
        }
        let bench = app.workbench, asks = bench.place?.asks, hasIcons = bench.hasIconColumn
        return Wall(
            window: window?.frame.width ?? 0, list: column(left, folded: 0, isWanted: true).whole,
            panel: column(
                right, folded: hasIcons ? InspectorController.iconColumn : 0,
                isWanted: !(hasIcons && bench.panelClosed)),
            sight: halves.sight, isZoomed: halves.zoom != nil && halves.sight == .web,
            columns: max(asks?.columns ?? 1, 1), note: asks?.note ?? 0, last: halves.last, isHeld: halves.isHeld)
    }

    /// By how much the chats' half will have changed once the columns stand as the rules have them. Out of sight it
    /// keeps its size.
    var chatsChange: CGFloat {
        guard halves.sight != .web else { return 0 }
        return halves.wall(in: halves.rules.middle(halves.stand)) - editors.view.frame.width
    }

    /// Follows what the halves show, the wall, and which of them has the keys.
    func followHalves(_ app: AppModel) {
        for part in [agentTab, agentTab.sign, pageSwipe.sign] {   // the list slides over them
            dock.superview?.addSubview(part, positioned: .below, relativeTo: dock)
        }
        panelOver.attach(beside: dock)
        left.edge.isTaken = { [weak self] in self?.agentTab.holds($0) == true }
        sides.forEach { $0.comeBack() }
        followList()
        followIcons(app)
        halves.onLayout = { [weak self] in self?.clearBars() }
        halves.buttons = [sidebarToggle, inspectorToggle, updatePill, agents]
        window?.initialFirstResponder = sidebar.outline   // not the terminal, which is behind it now
        let grip = halves.grip
        grip.onDrag = { [weak self] at in
            guard let self else { return }
            pull(to: halves.view.convert(at, to: nil).x + Card.gap / 2)
        }
        grip.onEnd = { [weak self] in self?.endPull() }
        grip.onDouble = { [weak self] in self?.put(chats: nil) }
        split.onDivider = { [weak self] in self?.followWall() }
        grip.onStep = { [weak self] in self?.step($0) }
        keysWatch = window?.observe(\.firstResponder, options: [.new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.keysMoved(to: window.firstResponder) }   // it changes on the main thread
        }
    }

    /// Shows the halves as they were left, once there is something to bring the pages.
    func restoreHalves() {
        let own = UserDefaults.standard.dictionary(forKey: Self.ownKey) as? [String: Double] ?? [:]
        for (pages, wide) in own { Int(pages).map { halves.own[$0] = CGFloat(wide) } }
        let sight = UserDefaults.standard.string(forKey: Self.sightKey).flatMap(Sight.init) ?? .chats
        app.workbench.see(sight)
    }

    /// Shows the chats, a page, or both (`Workbench.see`). The keys leave a half that goes.
    func show(_ sight: Sight) {
        if peeking === left, hides(left) { endPeek(animated: false) }
        let hadKeys = webHoldsKeys, page = app.workbench.place?.view
        let ride = ride()
        if halves.pulled == nil { editors.letWidthGo() }
        middle.minimumThickness = sight == .both ? Wall.tightest : Wall.leastMiddle
        halves.show(sight, page: page)
        if sight != .web { editors.mainArea?.reshape() }   // out of sight nothing there is drawn anew
        for part in [bar, bar.nav] as [NSView] { part.isHidden = sight == .web }
        // Beside a page the two arrows would read as the page's own. Their keys work as before.
        for arrow in [bar.back, bar.forward] { arrow.isHidden = sight == .both }
        searchCentred.isActive = sight == .chats
        bar.stands(besidePage: sight == .both)
        followWall(resized: true, rides: false)
        ride()
        UserDefaults.standard.set((halves.zoom?.sight ?? sight).rawValue, forKey: Self.sightKey)
        if sight == .web, !hadKeys { app.workbench.place?.focus() }
        if sight == .chats, hadKeys { app.workbench.focusChats() }
    }

    /// Gives everything its place by the rules: the side columns that give way fold, those with room again open, and as
    /// many pages stand open as then fit. Alone in sight, the chats have the panels step aside, or come back, only as
    /// the window is `resized`: not while a column's edge is pulled over them. `moves`: the columns about to go or
    /// come. `rides`: what stands on the list's edge goes with it.
    func followWall(after moves: Moves = [], resized: Bool = false, rides: Bool = true) {
        let rules = rules(after: moves), isWanted = rules.panel.isWanted
        var stand = rules.stand
        if halves.sight == .chats, !resized, !halves.isAside, stand.panel == .away {
            stand.panel = isWanted ? .whole : .folded
        }
        halves.follow(rules, stand)
        if !panelOver.isUp || !isWanted || stand.panel != .folded || hides(right) { landPanel() }
        if halves.sight != .chats, let place = app.workbench.place {   // first: what folds below lays the window out
            var room = place.room
            (room.open, room.isZoomed) = (stand.pages < rules.columns ? stand.pages : .max, rules.isZoomed)
            place.room = room
        }
        // A column on its way out leaves its room to the others once it's gone.
        guard !isSliding, !moves.contains(where: \.collapsed) else { return }
        let goes = rules.list > 0 && !stand.list, turns = goes != dock.isAside
        let folds = turns || !isStanding(stand.panel)
        let ride = turns && rides ? ride() : {}
        if folds { GhosttyTerminalView.holdSize(true) }
        if goes, turns { dock.stepAside(max(rules.list, left.widths.least)) }
        if goes { left.fold(to: 0) }
        app.workbench.panelGivesWay = isWanted && stand.panel != .whole
        if rules.panel.whole > 0, !app.settings[SettingKeys.inspectorAutoHide] { stepAside(stand.panel == .away) }
        // First: off the column the list would push it wider, and so would the pill, still in the list's row.
        agents.isWanted = halves.sight != .chats && (goes || left.autoHide) && !inFocusMode
        standNav()
        if !goes, turns { dock.stepAside(nil) }
        if !goes { left.fold(to: nil) }
        left.edge.isHidden = !goes && !hides(left)
        sidebar.summary.isHidden = goes && app.settings[SettingKeys.projectsBar]   // it stands where the pill does
        // Pulled wider than this, a column would fold another, or itself, under the pointer.
        let spare = halves.sight == .chats ? .infinity : max(rules.spare(stand, stand.pages), 0)
        if left.folded == nil {
            left.widths.most = max(min(left.unfolded + spare, Self.widestList), left.widths.least)
        }
        if right.folded == nil {
            right.widths.most = max(min(right.unfolded + spare, Self.widestPanel), right.widths.least)
        }
        guard folds else { return }
        window?.contentView?.layoutSubtreeIfNeeded()
        GhosttyTerminalView.holdSize(false)
        // A list that was put away isn't seen going, and an edge that is pulled goes with the hand.
        if turns { slideList(out: goes, animated: !left.item.isCollapsed && halves.pulled == nil) }
        ride()
    }
    /// The panel over the page is back in its column, before that opens or goes.
    private func landPanel() {
        if panelOver.isUp { endPeek(animated: false) } else { panelOver.go(animated: false) }
    }
    /// What stands on the edge between the list and the middle goes with it, once what is returned runs: what was there
    /// goes to its new place, and what comes in sight comes with the sidebar's button, so none crosses another.
    private func ride() -> () -> Void {
        let riders = [bar, bar.nav, sidebarToggle, updatePill, agents] as [NSView], root = window?.contentView
        let before = riders.map { $0.isHidden ? nil : $0.placeInWindow }, toggle = sidebarToggle.placeInWindow.x
        guard window?.isVisible == true, halves.pulled == nil else { return {} }
        return { [sidebarToggle] in
            root?.layoutSubtreeIfNeeded()
            for (rider, was) in zip(riders, before) where !rider.isHidden {
                let now = rider.placeInWindow
                rider.slide(from: NSPoint(x: was?.x ?? now.x + toggle - sidebarToggle.placeInWindow.x, y: now.y))
                if was == nil { rider.fadeIn(Motion.base, anew: true) }
            }
        }
    }
    /// Whether the panels stand so already.
    private func isStanding(_ panel: Wall.Stand.Panel) -> Bool {
        panel == .away ? right.item.isCollapsed : !halves.isAside && (panel == .folded) == (right.folded != nil)
    }
    /// The panels go out of the window's room, icons and all, or stand in their column again, whole or folded.
    private func stepAside(_ goes: Bool) {
        if goes, !right.item.isCollapsed {
            if right.folded == nil { right.openWidth = right.column.frame.width }
            (halves.isAside, right.item.isCollapsed) = (true, true)
        } else if !goes {
            if halves.isAside {
                halves.isAside = false
                if app.workbench.iconsAlone { foldInspector() }   // comes back no wider than it will stand
                // AppKit makes the window wider by a column that comes back at once, unless its size is held.
                let root = split.view, now = root.bounds.size
                let size = [
                    root.widthAnchor.constraint(equalToConstant: now.width),
                    root.heightAnchor.constraint(equalToConstant: now.height)
                ]
                NSLayoutConstraint.activate(size)
                right.item.isCollapsed = false
                NSLayoutConstraint.deactivate(size)
            }
            foldInspector()
        }
    }
    /// Whether a side column is folded, or gone, only for want of room.
    func gaveWay(_ side: Side) -> Bool {
        side === left
            ? left.folded != nil
            : halves.isAside || right.folded != nil && app.workbench.panelGivesWay
    }
    /// The user opened a side column by hand. Beside a page it stays from then on, and so does one that gave way.
    func opened(_ side: Side) {
        halves.isHeld = halves.sight != .chats || gaveWay(side)
        halves.last = side === left ? .list : .panel
    }
    /// Whether there is room for a side column beside what is in sight, once the user opens it.
    func hasRoom(for side: Side) -> Bool {
        guard halves.sight != .chats else { return true }
        var rules = rules(after: [(side, false)])
        (rules.last, rules.isHeld) = (side === left ? .list : .panel, true)
        return side === left ? rules.stand.list : rules.stand.panel == (rules.panel.isWanted ? .whole : .folded)
    }
    /// Opens a side column that gave way, or that an older Kelp left closed.
    func open(_ side: Side) {
        opened(side)
        if side === right { UserDefaults.standard.set(false, forKey: "inspector.collapsed") }
        guard side.item.isCollapsed else { return followWall() }
        halves.isAside = false
        slide([(side, false)])
    }
    /// Lets a column that was opened by hand give way again, as it had before. False when there is room for it.
    func letGo(_ side: Side) -> Bool {
        guard halves.isHeld, halves.last == (side === left ? .list : .panel) else { return false }
        (halves.isHeld, halves.last) = (false, side === left ? .panel : .list)
        followWall()
        return gaveWay(side)
    }

    /// The page's first row starts after the window's own buttons while it is under them, and ends before the panels'.
    private func clearBars() {
        placeAgentTab()
        guard halves.sight != .chats, let page = halves.page, let place = app.workbench.place else { return }
        let shown = page.convert(page.bounds, to: nil)
        func over(_ button: NSView) -> NSRect? { button.isHidden ? nil : button.convert(button.bounds, to: nil) }
        let start = (over(agents) ?? over(sidebarToggle)).map { $0.maxX + Metrics.gap - shown.minX } ?? 0
        let end = over(inspectorToggle).map { shown.maxX - $0.minX + Metrics.gap } ?? 0
        let clear = (start: halves.sight == .web ? max(start, 0) : 0, end: max(end, 0))
        if place.clear != clear { place.clear = clear }
        place.room.pull = halves.pull
    }

    /// The user's agent stands at the page's edge, in the middle of what the wall is pulled by. The signs come out of
    /// their edges at that height.
    private func placeAgentTab() {
        guard let root = agentTab.superview else { return }
        let grip = halves.grip.convert(halves.grip.bounds, to: root)
        func put(_ part: NSView, x: CGFloat) {
            part.setFrameOrigin(NSPoint(x: x, y: (grip.midY - part.frame.height / 2).rounded()))
        }
        put(agentTab, x: grip.minX)
        put(agentTab.sign, x: grip.minX)
        put(pageSwipe.sign, x: grip.minX - PullSign.size.width)   // with the chats alone the wall is at their end
        window?.invalidateCursorRects(for: agentTab)
    }

    // MARK: the wall

    /// The wall goes with the pointer. What the chats' half shows is laid out for its new width once the wall rests, or
    /// is let go: a long chat takes longer to lay out than the pointer's next move.
    private func pull(to x: CGFloat) {
        if halves.pulled == nil {
            editors.holdWidth(trailing: false)
            halves.pulled = 0
        }
        let next = rules().pulled(to: x)
        halves.pulled = next.chat
        halves.view.needsLayout = true
        if next.sight != halves.sight { app.workbench.see(next.sight) }
        halves.rest.after(Motion.base) { [weak self] in
            self?.editors.letWidthGo()
            self?.window?.contentView?.layoutSubtreeIfNeeded()
            self?.editors.holdWidth(trailing: false)
        }
    }
    private func endPull() {
        guard let wide = halves.pulled else { return }
        halves.pulled = nil
        halves.rest.cancel()
        editors.letWidthGo()
        if halves.sight == .both { return put(chats: wide) }
        app.workbench.changePanel()
        followWall()
    }
    /// Leaves the chats so wide beside as many pages as stand open now, or as the rules have them without a width.
    private func put(chats wide: CGFloat?) {
        let pages = halves.stand.pages, middle = halves.view.bounds.width
        halves.own[pages] = wide.map { halves.rules.chat(in: middle, pages: pages, own: $0).rounded() }
        let own = halves.own.map { (String($0), Double($1)) }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: own), forKey: Self.ownKey)
        followWall()
    }
    /// An arrow key moves the wall a step. From an end it comes back to its last place.
    private func step(_ way: Int) {
        guard halves.sight == .both else { return app.workbench.see(.both) }
        let at = halves.view.convert(NSPoint(x: halves.wall(in: halves.view.bounds.width), y: 0), to: nil).x
        let next = rules().pulled(to: at + CGFloat(way) * 120)
        if next.sight == .both { put(chats: next.chat) } else { app.workbench.see(next.sight) }
    }

    // MARK: the keys

    /// Whether the keys are in the page's half.
    var webHoldsKeys: Bool {
        guard let page = halves.page, let view = window?.firstResponder as? NSView else { return false }
        return view.isDescendant(of: page)
    }
    /// Notes which half has the keys: the commands are for it, and the other's bar shows that it hasn't.
    private func keysMoved(to responder: NSResponder?) {
        guard halves.sight == .both, let view = responder as? NSView else { return }
        if let page = halves.page, view.isDescendant(of: page) {
            app.workbench.webHasKeys = true
        } else if view.isDescendant(of: editors.view) {
            app.workbench.webHasKeys = false
        }
    }
}
