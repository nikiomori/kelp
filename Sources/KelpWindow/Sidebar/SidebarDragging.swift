import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI
import WorkbenchKit

/// Dragging rows among their siblings, folders in from Finder, and files, pages and parts of pages into an agent.
extension SidebarController {
    // MARK: dragging: rows among their own, folders from Finder

    static let rowType = NSPasteboard.PasteboardType("dev.kelp.sidebar-row")

    /// Lets projects, a project's groups and its chats be dragged.
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        if let node = item as? Node, case .agent(let chat) = node.kind { return chatWriter(node, chat) }
        // A group under the chat that made it stays there, because its place is that chat's place.
        guard let node = item as? Node, node.id != nil, node.under == nil else { return nil }
        if case .project(let id) = node.kind, NoProject.holds(app.repo(id)) { return nil }   // always last
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(node.key, forType: Self.rowType)
        return pasteboardItem
    }
    func outlineView(
        _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint,
        forItems items: [Any]
    ) {
        card.close()
        chatsLifted(items)
    }
    func outlineView(
        _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt point: NSPoint,
        operation: NSDragOperation
    ) { chatsDropped() }

    /// The dragged row and where it lands among its siblings. It lands before the block the pointer is over (the row
    /// and what's under it), or after that block once the pointer is past its middle. A workspace stays in its project.
    private func move(_ info: NSDraggingInfo) -> (node: Node, parent: Node?, index: Int)? {
        let pb = info.draggingPasteboard
        guard info.draggingSource as? NSOutlineView === outline, pb.pasteboardItems?.count == 1,
            let key = pb.string(forType: Self.rowType), let node = node(key)
        else { return nil }
        let parent = outline.parent(forItem: node) as? Node
        let siblings = parent?.children ?? roots
        let point = outline.convert(info.draggingLocation, from: nil)
        var over = outline.item(atRow: outline.row(at: point)) as? Node
        while let row = over, outline.parent(forItem: row) as? Node !== parent {
            over = outline.parent(forItem: row) as? Node
        }
        guard let target = over, let index = siblings.firstIndex(of: target) else {
            return parent == nil ? (node, nil, siblings.count) : nil
        }
        var last = target
        while outline.isItemExpanded(last), let child = last.children.last { last = child }
        let block = outline.rect(ofRow: outline.row(forItem: target)).union(
            outline.rect(ofRow: outline.row(forItem: last)))
        return (node, parent, point.y < block.midY ? index : index + 1)
    }

    private static func folders(_ info: NSDraggingInfo) -> [String] {
        info.draggingPasteboard.fileURLs.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }.map(\.path)
    }
    /// The agent on row `row`, whose row a held file opens (`SidebarOutline.springs`).
    func agent(atRow row: Int) -> String? {
        guard case .agent(let id)? = (outline.item(atRow: row) as? Node)?.kind else { return nil }
        return id
    }
    /// The agent's row a file is over and the group with its tab in front, once its row sprang it open (or it already
    /// was): the file dropped there lands as on its pane, so the agent types the path.
    private func agentDrop(_ info: NSDraggingInfo) -> (node: Node, group: GroupView)? {
        guard info.draggingPasteboard.types?.contains(.fileURL) == true else { return nil }
        let row = outline.row(at: outline.convert(info.draggingLocation, from: nil))
        guard let id = agent(atRow: row), let node = outline.item(atRow: row) as? Node,
            let group = app.workbench.editorInSight?.front(session: id)
        else { return nil }
        return (node, group)
    }
    /// The chat's row a page or a part of one is over, when the chat takes it. The row needn't open first.
    private func giftDrop(_ info: NSDraggingInfo) -> (node: Node, session: String, gift: ChatGift)? {
        let row = outline.row(at: outline.convert(info.draggingLocation, from: nil))
        guard let gift = app.workbench.gift(on: info.draggingPasteboard), let id = agent(atRow: row), gift.goes(to: id),
            let node = outline.item(atRow: row) as? Node
        else { return nil }
        return (node, id, gift)
    }
    /// Lights up the chats that take what is dragged.
    func followGift() {
        track(owner: self, now: false) { [app] in
            app.workbench.takers
        } changed: { [weak self] takers in
            self?.outline.enumerateAvailableRowViews { view, row in
                (view as? SidebarRowView)?.takesGift = self?.agent(atRow: row).map(takers.contains) ?? false
            }
        }
    }
    func outlineView(
        _ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
        proposedChildIndex index: Int
    ) -> NSDragOperation {
        let types = info.draggingPasteboard.types ?? []
        let joins = types.contains(Self.chatType) && (!types.contains(Self.rowType) || inMiddle(info))
        if types.contains(Self.rowType), !joins || chatDrop(info) == nil {
            lightGroups(over: nil)
            guard let drop = move(info) else { return [] }
            outlineView.setDropItem(drop.parent, dropChildIndex: drop.index)
            return .move
        }
        if types.contains(Self.chatType) {
            let drop = chatDrop(info)
            lightGroups(over: drop?.group)
            guard let drop, let node = workspaceNode(drop.group) else { return [] }
            outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .move
        }
        if let drop = giftDrop(info) {
            outlineView.setDropItem(drop.node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return info.draggingSourceOperationMask
        }
        if let drop = agentDrop(info) {
            outlineView.setDropItem(drop.node, dropChildIndex: NSOutlineViewDropOnItemIndex)   // on the agent's row
            return .copy
        }
        guard !Self.folders(info).isEmpty else { return [] }
        outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)   // the whole list, not a row
        return .copy
    }
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int)
        -> Bool
    {
        if index != NSOutlineViewDropOnItemIndex, let drop = move(info) {
            var rows = drop.parent?.children ?? roots
            guard let from = rows.firstIndex(of: drop.node) else { return false }
            rows.insert(drop.node, at: drop.index)
            rows.remove(at: from < drop.index ? from : from + 1)
            app.reorder(rows.compactMap(\.id))
            return true
        }
        if let drop = chatDrop(info) {
            Task { await WorkspaceActions(app).move(drop.chats, to: drop.group) }
            return true
        }
        if let drop = giftDrop(info) {
            drop.gift.give(to: drop.session)
            return true
        }
        if let drop = agentDrop(info) { return drop.group.drop(info, inFront: true) }
        let folders = Self.folders(info)
        for folder in folders { app.workbench.addProject(path: folder) }
        return !folders.isEmpty
    }
}
