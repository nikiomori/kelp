import AppKit
import Core
import DesignKit
import KelpKit

/// A folder an agent named, ⌘-clicked in its chat, shows in the tree (`Workbench.reveal(_:inPanel:)`).
extension FilesPanel: RevealsPath {
    /// Shows `path`, a folder under the panel's root: the search or filter is cleared so the tree shows, the folders
    /// on the way and the folder itself open, and its row is chosen, scrolled to and lit (`ListRowView.light`). The
    /// focus stays where it is. A folder inside an ignored one that isn't read yet lights the nearest folder shown.
    /// Until the whole tree is on show (before the first listing, or while the filter goes), it waits for it.
    func reveal(_ path: String) {
        let path = (path as NSString).standardizingPath, root = (root as NSString).standardizingPath
        guard let rel = Paths.relative(path, to: root) else { return }
        pendingReveal = rel
        if !search.stringValue.isEmpty {
            search.stringValue = ""
            showSearchOptions()
            runSearch()
        }
        revealPending()
    }

    /// Lights the folder `reveal` asked for, once the whole tree is on show.
    func revealPending() {
        guard let rel = pendingReveal, !nodes.isEmpty, !isNarrowed, treeBase != nil else { return }
        pendingReveal = nil
        var list = nodes, found: FileNode?, acc = ""
        for part in rel.split(separator: "/") {
            acc = acc.isEmpty ? String(part) : acc + "/" + part
            guard let child = list.first(where: { $0.path == acc }) else { break }
            outline.expandItem(child)
            found = child
            list = child.children ?? []
        }
        guard let found else { return }
        let row = outline.row(forItem: found)
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        (outline.rowView(atRow: row, makeIfNecessary: true) as? ListRowView)?.light()
    }
}
