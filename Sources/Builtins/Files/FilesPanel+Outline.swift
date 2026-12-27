// The file tree's outline: its rows, expanding folders, and drag and drop.
import AppKit
import Core
import DesignKit
import KelpKit
import Quartz

extension FilesPanel {
    // MARK: outline
    func outlineView(_ tree: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? FileNode)?.children?.count ?? (item == nil ? nodes.count : 0)
    }
    func outlineView(_ tree: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? FileNode)?.children?[index] ?? nodes[index]
    }
    func outlineView(_ tree: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? FileNode)?.children != nil }
    func outlineView(_ tree: NSOutlineView, viewFor tc: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let cell = tree.makeView(withIdentifier: FileRowCell.id, owner: nil) as? FileRowCell ?? FileRowCell()
        let badge: (String, NSColor)? =
            status[node.path]?.badge
            ?? (node.children != nil && changedFolders.contains(node.path)
                ? (FileRowCell.changesDot, .secondaryLabelColor) : nil)
        cell.show(
            node.name,
            icon: app.fileIcons.image(node.name, folder: node.children != nil, expanded: tree.isItemExpanded(node)),
            badge: badge, dimmed: badge == nil && node.ignored, size: size(node))
        cell.onHover = { [weak self, weak cell, weak node] on in
            if let self, let cell { hover(on ? node : nil, over: cell) }
        }
        return cell
    }
    /// Reads an ignored folder's files only when the folder opens, because node_modules can hold 100k.
    func outlineViewItemWillExpand(_ note: Notification) {
        guard let node = note.userInfo?["NSObject"] as? FileNode, node.unread, let current = worktree else { return }
        node.unread = false
        Task {
            let entries = await app.call(FilesIgnored(id: current.id, folder: node.path + "/")) ?? []
            guard worktree?.id == current.id else { return }
            opened[node.path] = entries
            node.read(entries)
            outline.reloadItem(node, reloadChildren: true)
        }
    }
    // Reloads the row, because themes may draw open folders differently.
    func outlineViewItemDidExpand(_ note: Notification) { reloadRow(of: note) }
    func outlineViewItemDidCollapse(_ note: Notification) {
        if let node = note.userInfo?["NSObject"] as? FileNode, node.ignored, node.children != nil {
            node.unread = true   // nothing pushes changes in it, so read it again when it opens
            opened = opened.filter { $0.key != node.path && !$0.key.hasPrefix(node.path + "/") }
        }
        reloadRow(of: note)
    }
    private func reloadRow(of note: Notification) {
        let row = outline.row(forItem: note.userInfo?["NSObject"])
        if row >= 0 { outline.reloadData(forRowIndexes: [row], columnIndexes: [0]) }
    }
    /// Applies a listing with a few files added or removed. They go in where they belong and out where they were, and
    /// only those rows move, so the rest keep their cells, open folders, selection and scroll. Returns false when the
    /// tree must be built again (a file became a folder).
    func patchTree(added: [String], removed: [String]) -> Bool {
        // The outline asks for a row when it first needs it, by the number of rows it was last told. It takes all of
        // them now: asked for later, one that is gone would be past the end.
        for row in 0..<outline.numberOfRows { _ = outline.item(atRow: row) }
        guard let edits = FileNode.patch(&nodes, added: added, removed: removed) else { return false }
        // Only rows in a folder on show are inserted or removed. A closed folder, or one inside a closed folder, is
        // reloaded instead, and asks for its rows again when it opens.
        let live = edits.map { edit in
            edit.parent.map { outline.row(forItem: $0) >= 0 && outline.isItemExpanded($0) } ?? true
        }
        outline.beginUpdates()
        for (edit, live) in zip(edits, live) where live {
            if edit.inserted {
                outline.insertItems(at: [edit.index], inParent: edit.parent, withAnimation: [])
            } else {
                outline.removeItems(at: [edit.index], inParent: edit.parent, withAnimation: [])
            }
        }
        outline.endUpdates()
        for case let (edit, false) in zip(edits, live) { outline.reloadItem(edit.parent, reloadChildren: true) }
        return true
    }

    // Dragging files out of the tree (to Finder, or to a terminal, which puts them in the agent's prompt), and within
    // the tree, which moves them.
    func outlineView(_ tree: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        (item as? FileNode).map { URL(fileURLWithPath: root).appendingPathComponent($0.path) as NSURL }
    }
    func outlineView(
        _ tree: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int
    ) -> NSDragOperation {
        guard (item as? FileNode)?.children != nil || item == nil else { return [] }
        return info.draggingSource as? NSOutlineView === outline ? .move : .copy
    }
    func outlineView(_ tree: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex: Int) -> Bool {
        let destDir = URL(fileURLWithPath: root).appendingPathComponent((item as? FileNode)?.path ?? "")
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        if info.draggingSource as? NSOutlineView === outline {
            let pairs = urls.filter {
                $0.deletingLastPathComponent().standardizedFileURL != destDir.standardizedFileURL
            }
            .map { FileMove(from: $0.path, to: destDir.appendingPathComponent($0.lastPathComponent).path) }
            move({ pairs }, unique: true, undo: String(localized: "Move"))
            return true
        }
        copy(urls.map(\.path), into: destDir.path, undo: String(localized: "Copy"))
        return true
    }
}
