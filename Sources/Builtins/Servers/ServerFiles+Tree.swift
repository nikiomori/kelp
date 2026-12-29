// The tree on a server's page: its rows, its menu, narrowing by name and dragging files out.
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension ServerFiles {
    func setUpTree() {
        outline.rowSizeStyle = .custom
        outline.rowHeight = TextSize.of(Metrics.row)
        outline.indentationPerLevel = Metrics.indentStep
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        outline.onSpace = { [weak self] in self?.preview() }
        outline.onReturn = { [weak self] in self?.openChosen() }
        outline.onOpen = { [weak self] in self?.openChosen() }
        outline.menu = NSMenu()
        outline.menu?.delegate = self
        outline.setAccessibilityLabel(String(localized: "Files"))
        search.delegate = self
    }

    private func node(at row: Int) -> HostNode? { outline.item(atRow: row) as? HostNode }
    var openFolders: [HostNode] {
        (0..<outline.numberOfRows).compactMap(node(at:)).filter { $0.isFolder && outline.isItemExpanded($0) }
    }

    // MARK: rows

    func outlineView(_ outline: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        tree.rows(item as? HostNode).count
    }
    func outlineView(_ outline: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        tree.rows(item as? HostNode)[index]
    }
    func outlineView(_ outline: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? HostNode)?.isFolder == true
    }
    func outlineView(_ outline: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { outline.listRowView() }
    func outlineView(_ outline: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? HostNode else { return nil }
        let cell = outline.makeView(withIdentifier: FileRowCell.id, owner: nil) as? FileRowCell ?? FileRowCell()
        let locked = !node.entry.readable
        cell.show(
            node.entry.name,
            icon: app.fileIcons.image(
                node.entry.name, folder: node.isFolder, expanded: outline.isItemExpanded(node)),
            badge: nil, dimmed: locked, locked: locked)
        cell.onHover = { [weak self, weak cell, weak node] on in
            guard let self, let cell, on, let node else { return self?.card.closeSoon() ?? () }
            showCard(node, over: cell)
        }
        return cell
    }

    /// Shows the tree as it is now; the open folders, the chosen row and the scroll stay.
    func reloadRows() {
        let chosen = outline.item(atRow: outline.selectedRow) as? HostNode
        settling = true
        outline.reloadData()
        let row = chosen.map { outline.row(forItem: $0) } ?? -1
        if row >= 0 { outline.selectRowIndexes([row], byExtendingSelection: false) }
        settling = false
    }

    /// Opens the folders over `path` and chooses it: a folder opens, a file shows.
    func reveal(_ path: String) {
        settling = true
        for folder in HostTree.above(path) { tree.node(folder).map { outline.expandItem($0) } }
        settling = false
        guard path != "/", let node = tree.node(path) else { return }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        if node.isFolder { withoutReading { outline.expandItem(node) } }
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        Self.remember(path, host)
    }
    private func withoutReading(_ work: () -> Void) {
        settling = true
        work()
        settling = false
    }

    /// A folder the user can't look into doesn't open: the pane says who can.
    func outlineView(_ outline: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        guard let node = item as? HostNode, !settling else { return true }
        guard node.entry.readable, connected || node.children != nil else {
            open(node)
            return false
        }
        return true
    }
    /// Reads the folder each time it opens; what it held last time shows meanwhile.
    func outlineViewItemDidExpand(_ note: Notification) {
        guard let node = note.userInfo?["NSObject"] as? HostNode else { return }
        reloadIcon(node)
        guard !settling, tree.filter.isEmpty, connected else { return }
        Self.remember(node.path, host)
        Task { await list([node.path]) }
    }
    func outlineViewItemDidCollapse(_ note: Notification) {
        if let node = note.userInfo?["NSObject"] as? HostNode { reloadIcon(node) }
    }
    /// Draws the folder's row again, because themes may draw open folders differently.
    private func reloadIcon(_ node: HostNode) {
        let row = outline.row(forItem: node)
        if row >= 0 { outline.reloadData(forRowIndexes: [row], columnIndexes: [0]) }
    }

    // MARK: choosing

    /// A click opens a folder or closes it; a file shows as it is chosen.
    @objc private func clicked() {
        guard let node = node(at: outline.clickedRow), node.isFolder else { return }
        if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
    }
    func outlineViewSelectionDidChange(_ note: Notification) {
        walking.cancel()
        guard !settling, let node = node(at: outline.selectedRow), !node.isFolder else { return }
        // A held arrow key walks over files without reading each.
        guard NSApp.currentEvent?.type == .keyDown else { return open(node) }
        walking.after(Motion.fast) { [weak self] in self?.open(node) }
    }
    /// ↩: a file opens in a tab, a folder opens or closes here.
    private func openChosen() {
        guard let node = node(at: outline.selectedRow) else { return }
        if node.isFolder {
            if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
        } else if HostFileWords.shown(node.entry) == .whole {
            HostFileActions.openInTab(app, host, node)
        } else {
            NSSound.beep()
        }
    }

    // MARK: menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let node = node(at: outline.clickedRow) { fill(menu, node) }
    }

    /// What can be done with a file or a folder. Nothing on the server can be changed from here.
    func fill(_ menu: NSMenu, _ node: HostNode) {
        menu.autoenablesItems = false
        let app = app, host = host, shown = HostFileWords.shown(node.entry)
        if !node.isFolder {
            menu.add(String(localized: "Open in Tab"), key: "\r") { HostFileActions.openInTab(app, host, node) }
                .isEnabled = shown == .whole
            let look = menu.add(String(localized: "Quick Look"), key: "y") { [weak self] in
                guard let self else { return }
                outline.selectRowIndexes([outline.row(forItem: node)], byExtendingSelection: false)
                preview()
            }
            look.isEnabled = shown == .whole || shown == .end
        }
        menu.add(String(localized: "Open Terminal Here")) {
            HostFileActions.openTerminal(app, host, folder: ServerFilePane.folder(node))
        }
        menu.addItem(.separator())
        if !node.isFolder {
            menu.add(String(localized: "Download…")) { HostCopy.download(node.path, from: host, in: app) }
                .isEnabled = node.entry.readable && node.entry.kind == .file
        }
        menu.add(String(localized: "Copy Path")) { copyText(node.path) }
    }

    @objc func showMore(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.add(String(localized: "Refresh"), key: "r") { [weak self] in self?.refresh() }.isEnabled = connected
        menu.add(String(localized: "Collapse All")) { [weak self] in
            self?.outline.collapseItem(nil, collapseChildren: true)
        }
        sender.popUpMenuBelow(menu)
    }

    // MARK: dragging out

    func outlineView(_ outline: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? HostNode, node.entry.kind == .file, node.entry.readable else { return nil }
        return HostFilePromise(app: app, host: host, node: node)
    }

    // MARK: narrowing by name, and going to a path

    /// Narrows the rows as a name is typed. A path waits for ↩.
    func controlTextDidChange(_ note: Notification) {
        let typed = search.stringValue.trimmingCharacters(in: .whitespaces)
        narrow(to: HostFileWords.isPath(typed) ? "" : typed)
    }
    func narrow(to text: String) {
        guard text != tree.filter else { return }
        if tree.filter.isEmpty { openBefore = openFolders }
        tree.narrow(to: text)
        reloadRows()
        withoutReading {
            outline.collapseItem(nil, collapseChildren: true)
            if text.isEmpty {
                openBefore.forEach { outline.expandItem($0) }
            } else {
                outline.expandItem(nil, expandChildren: true)
            }
        }
        let none = !text.isEmpty && tree.rows(nil).isEmpty
        state.show(
            none ? String(localized: "No Matches for “\(text)”") : nil, symbol: "magnifyingglass",
            text: none ? String(localized: "Only the folders you have opened are searched.") : nil)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
        let typed = search.stringValue.trimmingCharacters(in: .whitespaces)
        if HostFileWords.isPath(typed) {
            search.stringValue = ""
            go(to: typed)
        }
        window?.makeFirstResponder(outline)
        return true
    }

    // MARK: the card

    /// The card under the pointer: when it changed, its size, and who can read it.
    private func showCard(_ node: HostNode, over cell: NSView) {
        card.open { [weak self, weak cell] in
            guard let self, let cell, cell.window != nil else { return }
            card.show(
                Popover.host(HostEntryCard(node: node)), relativeTo: cell.bounds, of: cell, edge: .minX)
        }
    }
}

/// A file's or folder's card: its name, when it changed and its size, and whose it is.
private struct HostEntryCard: View {
    let node: HostNode
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            Text(node.entry.name).font(.ui(TextSize.body, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Group {
                let changed = String(localized: "changed \(HostFileWords.date(node.entry))")
                Text(node.isFolder ? changed : bytes(node.entry.bytes, file: true) + " · " + changed)
                Text(HostFileWords.access(node.entry))
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        .padding(Metrics.popoverInset)
        .frame(maxWidth: Metrics.popoverWidth + 2 * Metrics.popoverInset, alignment: .leading).fixedSize()
    }
}
