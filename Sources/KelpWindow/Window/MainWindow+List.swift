// The chats' list beside a page: it goes out of the window, and comes back over the page while the pointer rests at the
// window's edge or on the sidebar's button.
import AppKit
import DesignKit
@_spi(Window) import KelpKit

extension MainWindowController {
    /// The pointer that rests on the sidebar's button brings the list too; a click has it stay.
    func followList() {
        dock.card = sidebar.listCard
        NSLayoutConstraint.activate([
            navAfterToggle, agents.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            agents.leadingAnchor.constraint(equalTo: sidebarToggle.trailingAnchor, constant: Metrics.gap)
        ])
        sidebarToggle.onHover = { [weak self] on in
            guard on else { return self?.toggleRest.cancel() ?? () }
            self?.toggleRest.after(Motion.edgeRest) { [weak self] in
                guard let self else { return }
                peek(left)
            }
        }
    }
    /// Shows the list, laid out where it stands now, going out of the window or coming in.
    func slideList(out: Bool, animated: Bool = true) {
        if out {
            for list in [sidebar, sidebar.chats].compactMap({ $0 }) { list.card.close() }
            if (window?.firstResponder as? NSView)?.isDescendant(of: dock) == true {
                window?.makeFirstResponder(nil)   // also where no page can take them
                app.workbench.focusTab()
            }
        } else if !dock.isAside, peeking === left {   // it stays, with the pointer or without
            stopWatching()
            peeking = nil
        }
        dock.slide(out: out, animated: animated)
    }
    /// Brings a list that is out of sight, for a name to be typed in its row. It goes with the pointer's next move
    /// once it has it.
    func bringList() { bring(left) }
    /// Brings a panel that is out of sight, which goes once the pointer is anywhere else.
    func bring(_ side: Side) {
        peek(side)
        if peeking === side { peekReached = true }
    }

    /// Where a chat stands at the window's side: its row in the list, or that of what it is folded in. Nil while the
    /// list is out of sight or doesn't show it.
    func sideRow(of chat: String) -> NSRect? {
        if !agentTab.isHidden, agentTab.agent?.id == chat { return agentTab.solidInWindow }
        guard sidebarShown || dock.isAside && !dock.isOut, let card = sidebar.listCard else { return nil }
        for list in [sidebar, sidebar.chats].compactMap({ $0 }) where !list.outline.isHiddenOrHasHiddenAncestor {
            if let row = list.shownRow("a:" + chat) {
                let place = list.outline.convert(list.outline.rect(ofRow: row), to: nil)
                return place.intersection(card.convert(card.bounds, to: nil))
            }
        }
        return nil
    }
    /// The place under the window's bar for a chat with no row in sight: at the agents' pill, or at the window's edge.
    var sideEdge: NSRect {
        let tall = window?.contentView?.bounds.height ?? 0
        let pill = agents.isWanted ? sidebarToggle.frame.maxX + Metrics.gap - Metrics.gapWide : 0
        return NSRect(x: pill, y: tall - WindowBar.height - Metrics.inset, width: 0, height: 0)
    }

    // MARK: the pills in the bar

    /// Makes room for the update pill while an update is ready, and for the agents' while it shows.
    func followPill(_ app: AppModel) {
        track(owner: self) {
            app.updates.ready != nil
        } changed: { [weak self] in
            guard let self else { return }
            makeRoom($0) { [clearOfPill, summaryClearOfPill] shown in
                clearOfPill.isActive = shown
                summaryClearOfPill.isActive = shown
            }
        }
        agents.onWidth = { [weak self] in self?.halves.view.needsLayout = true }   // for the page's bar
        agents.onShow = { [weak self] shown, byItself in
            guard byItself else { return self?.standNav() ?? () }
            self?.makeRoom(shown) { _ in self?.standNav() }
        }
    }
    /// Out of sight, beside a page alone, the bar takes no room from the pill.
    func standNav() {
        let afterAgents = !agents.isHidden && halves.sight == .both
        (afterAgents ? navAfterToggle : navAfterAgents).isActive = false
        (afterAgents ? navAfterAgents : navAfterToggle).isActive = true
    }
    /// Moves what is after a pill in the bar over for it, or back once it's gone.
    private func makeRoom(_ shown: Bool, _ move: (Bool) -> Void) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(shown ? Motion.base : Motion.fast)
            ctx.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeIn)
            ctx.allowsImplicitAnimation = true
            move(shown)
            halves.view.needsLayout = true   // the page's bar keeps clear of the toggle
            window?.contentView?.layoutSubtreeIfNeeded()
        }
    }
}
