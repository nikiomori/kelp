// The main window's halves: which show, the wall between them, and what gives way beside it (the chats' list, the
// panels, the bars).
import AppKit
import Core
import DesignKit
import TerminalKit

extension MainWindowController {
    static let leastMiddle: CGFloat = 420, widestList: CGFloat = 400, widestPanel: CGFloat = 520
    /// How firmly the columns keep their width: a resized window widens what is between them, and what the title bar
    /// shows doesn't push them. A dragged divider does (`dragThatCannotResizeWindow`, 490).
    static let columnHold = NSLayoutConstraint.Priority(480)
    private static let sightKey = "window.sight", ownKey = "window.chats"

    typealias Moves = [(side: Side, collapsed: Bool)]
    /// The rules of the room in the window as it is, or as it will be after `moves`. A side put away takes none.
    private func rules(after moves: Moves = []) -> Wall {
        func column(_ side: Side, folded: CGFloat, isWanted: Bool) -> Wall.Column {
            let goes = moves.first { $0.side === side }?.collapsed ?? side.item.isCollapsed
            let isAside = side === right && halves.isAside && !onOwnScreen
            return hides(side) || goes && !isAside
                ? .init() : .init(whole: side.unfolded, folded: folded, isWanted: isWanted)
        }
        let bench = app.workbench, asks = bench.place?.asks, hasIcons = bench.hasIconColumn
        return Wall(
            window: window?.frame.width ?? 0, list: column(left, folded: SidebarController.cutWidth, isWanted: true),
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
        sides.forEach { $0.comeBack() }
        followIcons(app)
        halves.onLayout = { [weak self] in self?.clearBars() }
        halves.buttons = [sidebarToggle, inspectorToggle, updatePill]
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
        if peeking === left { endPeek(animated: false) }
        let hadKeys = webHoldsKeys, page = app.workbench.place?.view
        let ride = ride()
        if halves.pulled == nil { editors.letWidthGo() }
        middle.minimumThickness = sight == .both ? Wall.tightest : Self.leastMiddle
        halves.show(sight, page: page)
        if sight != .web { editors.mainArea?.reshape() }   // out of sight nothing there is drawn anew
        for part in [bar, bar.nav] as [NSView] { part.isHidden = sight == .web }
        searchCentred.isActive = sight == .chats
        bar.stands(besidePage: sight == .both)
        followWall(resized: true)
        ride()
        UserDefaults.standard.set((halves.zoom?.sight ?? sight).rawValue, forKey: Self.sightKey)
        if sight == .web, !hadKeys { app.workbench.place?.focus() }
        if sight == .chats, hadKeys { app.workbench.focusChats() }
    }

    /// Gives everything its place by the rules: the side columns that give way fold, those with room again open, and as
    /// many pages stand open as then fit. Alone in sight, the chats have the panels step aside, or come back, only as
    /// the window is `resized`: not while a column's edge is pulled over them. `moves`: the columns about to go or
    /// come.
    func followWall(after moves: Moves = [], resized: Bool = false) {
        let rules = rules(after: moves), isWanted = rules.panel.isWanted
        var stand = rules.stand
        if halves.sight == .chats, !resized, !halves.isAside, stand.panel == .away {
            stand.panel = isWanted ? .whole : .folded
        }
        halves.follow(rules, stand)
        if halves.sight != .chats, let place = app.workbench.place {   // first: what folds below lays the window out
            var room = place.room
            (room.open, room.isZoomed) = (stand.pages < rules.columns ? stand.pages : .max, rules.isZoomed)
            place.room = room
        }
        // A column on its way out leaves its room to the others once it's gone.
        guard !isSliding, !moves.contains(where: \.collapsed) else { return }
        let isCut = rules.list.whole > 0 && !stand.list, cuts = isCut != (left.folded != nil)
        let folds = cuts || !isStanding(stand.panel)
        if folds { GhosttyTerminalView.holdSize(true) }
        if cuts {
            dock.reach(nil)
            sidebar.cut(isCut)
        }
        if isCut { left.fold(to: SidebarController.cutWidth) }
        app.workbench.panelGivesWay = isWanted && stand.panel != .whole
        if rules.panel.whole > 0, !app.settings[SettingKeys.inspectorAutoHide] { stepAside(stand.panel == .away) }
        if !isCut { left.fold(to: nil) }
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
        if cuts, halves.pulled == nil { sidebar.glide() }   // an edge that is pulled goes with the hand
    }
    /// What stands on the edge between the list and the middle goes with it, once what is returned runs: what was there
    /// goes to its new place, and what comes in sight comes with the sidebar's button, so none crosses another.
    private func ride() -> () -> Void {
        let riders = [bar, bar.nav, sidebarToggle, updatePill] as [NSView], root = window?.contentView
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
            ? left.folded != nil && halves.sight == .both
            : halves.isAside || right.folded != nil && app.workbench.panelGivesWay
    }
    /// The user opened a side column by hand. Beside a page it stays from then on, and so does one that gave way.
    func opened(_ side: Side) {
        halves.isHeld = halves.sight != .chats || gaveWay(side)
        halves.last = side === left ? .list : .panel
    }
    /// Opens a side column that gave way, or that an older Kelp left closed.
    func open(_ side: Side) {
        opened(side)
        if side === right { UserDefaults.standard.set(false, forKey: "inspector.collapsed") }
        guard side.item.isCollapsed else { return followWall() }
        let moves = [(side: side, collapsed: false)]
        guard side === left || halves.sight == .chats || rules(after: moves).stand.panel != .away else {
            return NSSound.beep()   // it would be gone again at once
        }
        halves.isAside = false
        slide(moves)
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
        guard halves.sight != .chats, let page = halves.page, let place = app.workbench.place else { return }
        let shown = page.convert(page.bounds, to: nil)
        func over(_ button: NSView) -> NSRect? { button.isHidden ? nil : button.convert(button.bounds, to: nil) }
        let start = over(sidebarToggle).map { $0.maxX + Metrics.gap - shown.minX } ?? 0
        let end = over(inspectorToggle).map { shown.maxX - $0.minX + Metrics.gap } ?? 0
        let clear = (start: halves.sight == .web ? max(start, 0) : 0, end: max(end, 0))
        if place.clear != clear { place.clear = clear }
        place.room.pull = halves.pull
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

// MARK: where a chat stands at the window's side

extension MainWindowController {
    /// The place of a chat's row in the list, or of what it is folded in. Nil while the list doesn't show it.
    func sideRow(of chat: String) -> NSRect? {
        guard sidebarShown || left.folded != nil, let card = sidebar.listCard else { return nil }
        for list in [sidebar, sidebar.chats].compactMap({ $0 }) where !list.outline.isHiddenOrHasHiddenAncestor {
            if let row = list.shownRow("a:" + chat) {
                let place = list.outline.convert(list.outline.rect(ofRow: row), to: nil)
                return place.intersection(card.convert(card.bounds, to: nil))   // cut, the row goes on past the card
            }
        }
        return nil
    }
    /// The window's edge under its bar.
    var sideEdge: NSRect {
        let tall = window?.contentView?.bounds.height ?? 0
        return NSRect(x: 0, y: tall - WindowBar.height - Metrics.inset, width: 0, height: 0)
    }
}
