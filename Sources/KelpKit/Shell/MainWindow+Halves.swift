// The main window's halves: which show, the wall between them, and what gives way beside it (the chats' list, the
// bars).
import AppKit
import Core
import DesignKit

extension MainWindowController {
    static let leastMiddle: CGFloat = 420, widestList: CGFloat = 400
    /// How firmly the columns keep their width: a resized window widens what is between them, and what the title bar
    /// shows doesn't push them. A dragged divider does (`dragThatCannotResizeWindow`, 490).
    static let columnHold = NSLayoutConstraint.Priority(480)
    private static let sightKey = "window.sight", wallKey = "window.wall"

    /// How wide the window's middle is at least before the panels step aside: the chats' tabs need that much, and both
    /// halves their least.
    var roomBesidePanels: CGFloat { halves.sight == .both ? Wall.least : 640 }

    /// How wide the middle is in a window so wide. The panels keep their widths, and the middle isn't laid out yet when
    /// the window has just taken another size.
    func roomLeft(in width: CGFloat) -> CGFloat {
        sides.filter { !$0.item.isCollapsed }.reduce(width) { $0 - $1.column.frame.width }
    }

    /// The wall's rules in the window as it is. The list of chats put away takes no room, nor does its strip.
    /// `withList`: it is about to come back.
    private func wall(withList: Bool = false, panels: CGFloat? = nil) -> Wall {
        let away = hides(left) || left.item.isCollapsed && !withList
        return Wall(
            window: window?.frame.width ?? 0, list: away ? 0 : left.unfolded, strip: away ? 0 : AgentsStrip.width,
            panels: panels ?? (right.item.isCollapsed ? 0 : right.column.frame.width))
    }
    /// Where the wall stands: where it's pulled to or was put, as far as the rules let it, or else in the middle.
    private func stands(_ wall: Wall) -> CGFloat { wall.stands(halves.pulled ?? halves.place ?? wall.middle) }

    /// By how much the chats' half will have changed once these columns stand. Beside a page the wall has its say, and
    /// out of sight the half keeps its size.
    func chatsChange(_ moves: [(side: Side, collapsed: Bool)]) -> CGFloat {
        guard halves.sight != .web else { return 0 }
        func wide(_ side: Side) -> CGFloat {
            let goes = moves.first { $0.side === side }?.collapsed ?? side.item.isCollapsed
            return goes ? 0 : side.column.frame.width
        }
        let wall = wall(withList: wide(left) > 0, panels: wide(right))
        let edge = halves.sight == .both ? stands(wall) : wall.window - wide(right)
        return edge - wide(left) - editors.view.frame.width
    }

    /// Follows what the halves show, the wall, and which of them has the keys.
    func followHalves(_ app: AppModel) {
        sides.forEach { $0.comeBack() }
        followIcons(app)
        halves.wall = { [weak self] in self.map { $0.stands($0.wall()) } ?? 0 }
        halves.onLayout = { [weak self] in self?.clearBars() }
        let grip = halves.grip
        grip.onDrag = { [weak self] at in
            guard let self else { return }
            pull(to: halves.view.convert(at, to: nil).x + Card.gap / 2)
        }
        grip.onEnd = { [weak self] in self?.endPull() }
        grip.onDouble = { [weak self] in self?.put(wall: nil) }
        grip.onStep = { [weak self] in self?.step($0) }
        keysWatch = window?.observe(\.firstResponder, options: [.new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.keysMoved(to: window.firstResponder) }   // it changes on the main thread
        }
    }

    /// Shows the halves as they were left, once there is something to bring the pages.
    func restoreHalves() {
        halves.place = UserDefaults.standard.object(forKey: Self.wallKey).flatMap { $0 as? Double }.map { CGFloat($0) }
        let sight = UserDefaults.standard.string(forKey: Self.sightKey).flatMap(Sight.init) ?? .chats
        app.workbench.see(sight)
    }

    /// Shows the chats, a page, or both (`Workbench.see`). The keys leave a half that goes.
    func show(_ sight: Sight) {
        if peeking === left { endPeek(animated: false) }
        let hadKeys = webHoldsKeys, page = app.workbench.place?.view
        if halves.pulled == nil { editors.letWidthGo() }
        middle.minimumThickness = sight == .both ? Wall.least - Wall.foldsWeb / 2 : Self.leastMiddle
        halves.show(sight, page: page)
        if sight != .web { editors.mainArea?.reshape() }   // out of sight nothing there is drawn anew
        for part in [bar, bar.nav] as [NSView] { part.isHidden = sight == .web }
        searchCentred.isActive = sight == .chats
        bar.stands(besidePage: sight == .both)
        followWall()
        UserDefaults.standard.set(sight.rawValue, forKey: Self.sightKey)
        if sight == .web, !hadKeys { app.workbench.place?.focus() }
        if sight == .chats, hadKeys { app.workbench.focusChats() }
    }

    /// Puts the wall where it belongs now, with the list of chats open beside it while they have the room.
    func followWall(withList: Bool = false) {
        let wall = wall(withList: withList), at = stands(wall)
        halves.view.needsLayout = true
        let isStrip =
            wall.strip > 0 && (halves.sight == .web || halves.sight == .both && !wall.opensList(at))
        if !isStrip {   // dragged wider than this, the list would turn into its strip under the pointer
            let most = halves.sight == .both ? at - Wall.listFrom : Self.widestList
            left.widths.most = max(min(most, Self.widestList), left.widths.least)
        }
        guard isStrip != (left.folded != nil), !isSliding else { return }
        left.fold(to: isStrip ? AgentsStrip.width : nil, hiding: true)
        strip?.removeFromSuperview()
        strip = isStrip ? AgentsStrip(sidebar) : nil
        guard let strip, let root = window?.contentView else { return }
        strip.opens = left.unfolded
        strip.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(strip, positioned: .below, relativeTo: left.floater)
        // It rides on its column's edge, so it leaves with the column.
        NSLayoutConstraint.activate([
            strip.leadingAnchor.constraint(
                equalTo: left.column.trailingAnchor, constant: Card.gap - AgentsStrip.width),
            strip.topAnchor.constraint(equalTo: root.topAnchor, constant: WindowBar.height),
            strip.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Card.gap)
        ])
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
    }

    // MARK: the wall

    /// The wall goes with the pointer. What the chats' half shows is laid out for its new width once the wall rests, or
    /// is let go: a long chat takes longer to lay out than the pointer's next move.
    private func pull(to x: CGFloat) {
        if halves.pulled == nil { editors.holdWidth(trailing: false) }
        halves.pulled = x
        let next = wall().sight(at: x)
        if next == halves.sight { followWall() } else { app.workbench.see(next) }
        halves.rest.after(Motion.base) { [weak self] in
            self?.editors.letWidthGo()
            self?.window?.contentView?.layoutSubtreeIfNeeded()
            self?.editors.holdWidth(trailing: false)
        }
    }
    private func endPull() {
        guard let x = halves.pulled else { return }
        halves.pulled = nil
        halves.rest.cancel()
        editors.letWidthGo()
        if halves.sight == .both { put(wall: x) } else { followWall() }
    }
    /// Leaves the wall at `x`, or in the middle without one.
    private func put(wall x: CGFloat?) {
        halves.place = x.map { wall().stands($0).rounded() }
        UserDefaults.standard.set(halves.place.map { Double($0) }, forKey: Self.wallKey)
        followWall()
    }
    /// An arrow key moves the wall a step. From an end it comes back to its last place.
    private func step(_ way: Int) {
        guard halves.sight == .both else { return app.workbench.see(.both) }
        let wall = wall(), x = stands(wall) + CGFloat(way) * 120, next = wall.sight(at: x)
        if next == .both { put(wall: x) } else { app.workbench.see(next) }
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
    /// The place of a chat's icon in the strip or of its row in the list, or of what it is folded in. Nil while neither
    /// shows it.
    func sideRow(of chat: String) -> NSRect? {
        if let strip {
            return strip.rows.first { $0.node?.stands(for: chat) == true }.map { $0.convert($0.bounds, to: nil) }
        }
        guard sidebarShown else { return nil }
        for list in [sidebar, sidebar.chats].compactMap({ $0 }) where !list.outline.isHiddenOrHasHiddenAncestor {
            if let row = list.shownRow("a:" + chat) {
                return list.outline.convert(list.outline.rect(ofRow: row), to: nil)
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

extension SidebarController.Node {
    /// Whether this is the row of the chat, or the one it is folded in.
    fileprivate func stands(for chat: String) -> Bool {
        if case .agent(chat) = kind { true } else { hidden.contains(chat) }
    }
}
