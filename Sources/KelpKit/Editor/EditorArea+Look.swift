// A page looked at on a card over a group's chats: nothing under it moves, and the keys and ⌘W are for it.
import AppKit
import DesignKit
import WorkbenchKit

/// What lies over the chats: a page that stands small over one of them, and the tabs of both.
struct PageLook {
    let page: TabContent, card: NSView
    let tab: String, chat: String
}

extension Workbench {
    /// Shows `page`, which stands small over the chat `session`, on `card` over all the chats of its group. It goes
    /// back to its small picture with `endLook`, with ⌘W, and once something else is chosen there.
    package func look(at page: TabContent, of session: String, on card: NSView) {
        guard let (workspace, tab) = place(of: page), let area = editors?.area(workspace),
            let chat = area.layout.tab(uri: TabURI.session(session))
        else { return }
        area.show(PageLook(page: page, card: card, tab: tab, chat: chat.id))
    }
    package func endLook(at page: TabContent) { editors?.area(holding: page)?.endLook() }
}

extension EditorArea {
    fileprivate func show(_ next: PageLook) {
        endLook()
        if layout.focusedGroup?.selectedTab?.id != next.chat { select(next.chat, focus: false) }
        guard let room = view.superview else { return }   // not in the area: its panes are built anew under the card
        look = next
        room.pin(next.card)
        next.card.fadeIn(anew: true)
        view.window?.makeFirstResponder(next.card)
        track(owner: next.card) { [weak self] in
            self?.isOver(next) == true
        } changed: { [weak self] stays in
            if !stays, self?.look?.card === next.card { self?.endLook() }
        }
    }

    /// Whether the chat is in front still, and its page nowhere else.
    private func isOver(_ look: PageLook) -> Bool {
        layout.focusedGroup?.selectedTab?.id == look.chat && layout.isSmall(look.tab)
            && app.workbench.pageBeside(workspaceId) != look.tab
    }

    /// Takes the card away. Keys that were on it go back to the chat.
    func endLook() {
        guard let gone = look else { return }
        let hadKeys = hasKeys(gone)
        look = nil
        gone.card.removeFromSuperview()
        if hadKeys { focusSelected() }
    }

    /// The chats that count as read once they were looked at: none under a card.
    var sessionsInSight: [String]? { look == nil ? attendedSessions : nil }

    func hasKeys(_ look: PageLook) -> Bool {
        (view.window?.firstResponder as? NSView)?.isDescendant(of: look.card) == true
    }
}
