import AppKit
import Core
import DesignKit
import WorkbenchKit

extension EditorArea {
    /// Opens a file ⌘-clicked in a session's terminal. Once the panes are yours, it opens as a tab in the pane on the
    /// right of the session's, which the first such file makes, so the files you look at gather beside the agent. A
    /// file already open shows where it is; before any split by hand, Kelp's own layout places it as ever.
    func open(_ uri: String, split: SplitDirection?, rightOf session: String) {
        if let pane = nextDoor(to: session, for: uri) {
            open(uri, beside: pane)
            return
        }
        guard layout.manual == true, let tab = layout.tab(uri: TabURI.session(session)),
            let pane = layout.group(of: tab.id)
        else {
            open(uri, split: split)
            return
        }
        guard layout.fileTab(sameFileAs: uri, real: Self.realPath) == nil else {
            open(uri)
            return
        }
        zoomed = nil
        if let right = layout.root?.pane(rightOf: pane) {
            open(uri, beside: right)
        } else {
            open(uri, split: .right, beside: pane)
        }
    }

    /// The pane of the chat beside `session`'s, for a file opened from that: the file comes over the other chat, as a
    /// tab, where a third column would leave the chats less than they need (`Metrics.chatColumn`). So the chat you read
    /// stays as wide as it was, and closing the file brings the other back. Files that lie over `session`'s own move
    /// with it. nil where files have a pane, or can have.
    func nextDoor(to session: String, for uri: String) -> String? {
        guard !app.workbench.hasOnePane(workspaceId), let tab = layout.tab(uri: TabURI.session(session)),
            let pane = layout.group(of: tab.id), let root = layout.root
        else { return nil }
        let chats = layout.paneTabs.filter { isAwake($0) == true }, right = root.pane(rightOf: pane)
        let hasChat = { [layout] (pane: String) in layout.groups[pane]?.tabs.contains(where: chats.contains) == true }
        let isTiled = layout.manual != true
        // The only chat that runs: the files have a pane beside it, and keep that when another runs again.
        if isTiled, layout.over == tab.id, chats == [tab] { layout.over = nil }
        let lies = isTiled && layout.over == tab.id && chats.contains(tab)
        guard lies || layout.fileTab(sameFileAs: uri, real: Self.realPath) == nil && layout.tab(uri: uri) == nil else {
            return nil
        }
        if isTiled, !lies, let host = layout.over.flatMap(layout.group(of:)) { return came(over: host) }
        // The files have a pane already.
        if !lies, isTiled ? chats.count < layout.paneTabs.count : right.map(hasChat) == false { return nil }
        guard let next = right ?? root.pane(leftOf: pane), hasChat(next) else { return nil }
        let columns: CGFloat, width: CGFloat
        if isTiled {   // as `tile` would lay them out
            let panes = chats.count + 1, rows = (panes + 2) / 3
            (columns, width) = (CGFloat((panes + rows - 1) / rows), view.bounds.width)
        } else {
            (columns, width) = (3, [pane, next].reduce(0) { $0 + (groupViews[$1]?.bounds.width ?? 0) })
        }
        guard lies || width > 0 && width / columns < Metrics.chatColumn else { return nil }
        if isTiled { layout.over = layout.groups[next]?.tabs.first(where: chats.contains)?.id }
        if lies { reshape() }   // those that lie there first, then this one after them
        return came(over: next)
    }
    private func came(over pane: String) -> String {
        zoomed = nil
        return pane
    }
}
