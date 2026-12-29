import AppKit
import Core
import DesignKit
import KelpKit
import Quartz

/// An archive on its tab: what is inside, as an outline like the Files panel's. A file opens to read without the rest
/// being unpacked, and Unpack in the bar puts all of it in a folder beside the archive (`ArchiveView+Actions`).
@MainActor
final class ArchiveView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, PreviewInBar {
    /// An archive with at most this many files opens with its top folders open.
    private static let few = 100

    let app: AppModel, path: String
    private(set) var tree: ArchiveTree, problem: ArchiveProblem?
    /// Why the archive couldn't be asked about at all.
    private var failure: String?
    let outline = FilesOutline()
    private let state = EmptyStateView()
    private weak var bar: EditorStatusBar?
    private lazy var unpackButton = EditorStatusBar.button(
        String(localized: "Unpack"), tip: String(localized: "Unpack into a folder beside the archive")
    ) { [weak self] in self?.unpack() }

    /// The archive's password once the user gave it. It is kept only here, so it goes with the tab.
    var password: String?
    /// Asks for the password, again after a wrong one (a test answers by itself).
    lazy var askPassword: @MainActor (_ again: Bool) async -> String? = { [name] again in
        await Self.ask(for: name, again: again)
    }
    /// The file on its way out of the archive, and the unpacking. Each returns the path of what it made (tests wait for
    /// it).
    var opening: Task<String?, Never>?
    var unpacking: Task<String?, Never>? { didSet { unpackButton.isEnabled = unpacking == nil } }
    private(set) lazy var looks = HostLooks { [weak self] in await self?.copyToLook(at: $0) }
    private(set) lazy var quickLook = QuickLookList(urls: { [weak self] in self?.looked ?? [] }) { [weak self] event in
        guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
        self?.outline.keyDown(with: event)
        return true
    }

    /// Lists the archive at `url`, which is on this Mac.
    static func of(_ url: URL, app: AppModel) async -> ArchiveView {
        let listing = await app.tryCall(FilesArchive(path: url.path))
        let entries = listing.value?.entries ?? []
        let tree = await Task.detached { ArchiveTree(entries) }.value
        return ArchiveView(
            path: url.path, app: app, tree: tree, problem: listing.value?.problem, failure: listing.error)
    }

    init(path: String, app: AppModel, tree: ArchiveTree, problem: ArchiveProblem? = nil, failure: String? = nil) {
        (self.path, self.app, self.tree, self.problem, self.failure) = (path, app, tree, problem, failure)
        super.init(frame: .zero)
        outline.rowSizeStyle = .custom
        outline.rowHeight = TextSize.of(Metrics.row)
        outline.indentationPerLevel = Metrics.indentStep
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.onSpace = { [weak self] in self?.look() }
        outline.onReturn = { [weak self] in self?.openChosen() }
        outline.onOpen = { [weak self] in self?.openChosen() }
        outline.setAccessibilityLabel(String(localized: "Files"))
        pin(outline.plainList("f"))
        state.place(in: self)
        show()
        track(owner: self, now: false) {
            app.fileIcons.revision
        } changed: { [weak self] _ in
            guard let outline = self?.outline else { return }
            outline.reloadData(forRowIndexes: IndexSet(0..<outline.numberOfRows), columnIndexes: [0])
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    var name: String { (path as NSString).lastPathComponent }
    /// The view that takes the keys.
    var keys: NSView { outline }

    // MARK: what it shows

    /// Fills the outline, or says in one line why there is nothing in it.
    private func show() {
        outline.reloadData()
        if tree.files <= Self.few { tree.nodes.forEach { outline.expandItem($0) } }
        if let failure { return state.showError(failure, text: nil) }
        switch problem {
        case .unreadable?:
            state.showError(
                String(localized: "Kelp can’t read this archive. It’s damaged, or not an archive."), text: nil)
        case .needsZstd?:
            state.showError(
                String(localized: "Install zstd to read this archive."), text: nil, fix: "brew install zstd")
        case .damaged?, .tooLong?, nil:
            state.show(
                tree.nodes.isEmpty ? String(localized: "This archive is empty.") : nil, symbol: "archivebox")
        }
    }

    /// Says in the bar how many files there are and how big they get, and offers to unpack them.
    func fill(_ bar: EditorStatusBar) {
        self.bar = bar
        guard !tree.nodes.isEmpty else {
            bar.show(facts: [])
            return bar.show(actions: [])
        }
        let size = DesignKit.bytes(tree.bytes, file: true)
        var facts = [String(localized: "\(tree.files) files"), String(localized: "\(size) unpacked")]
        if problem == .damaged { facts.append(String(localized: "Damaged: only what can be read is listed")) }
        if problem == .tooLong { facts.append(String(localized: "Only the first files are listed")) }
        bar.show(facts: facts.map { EditorStatusBar.fact($0) })
        bar.show(actions: canUnpack ? [unpackButton] : [])
    }

    /// Whether the archive has a place beside it to unpack to. A copy has none: not one of a host's file, nor one taken
    /// out of another archive.
    var canUnpack: Bool { RemoteHost.copied(path) == nil && ArchiveCopies.origin(path) == nil }

    /// Shows the archive as it is now that it was written again; the open folders and the chosen row stay. One that is
    /// half written can't be read, so the last whole list stays until the next one.
    func showAgain(_ next: ArchiveView) {
        let isBroken = next.failure != nil || next.problem == .unreadable || next.problem == .damaged
        if isBroken, failure == nil, problem == nil { return }
        let open = (0..<outline.numberOfRows).compactMap(node(at:)).filter { outline.isItemExpanded($0) }.map(\.path)
        let was = chosen?.path
        (tree, problem, failure) = (next.tree, next.problem, next.failure)
        looks.forget()
        show()
        for path in open { FileNode.find(path, in: tree.nodes).map { outline.expandItem($0) } }
        let row = was.flatMap { FileNode.find($0, in: tree.nodes) }.map { outline.row(forItem: $0) } ?? -1
        if row >= 0 { outline.selectRowIndexes([row], byExtendingSelection: false) }
        if let bar { fill(bar) }
    }

    // MARK: rows

    private func node(at row: Int) -> FileNode? { outline.item(atRow: row) as? FileNode }
    /// The row the keys are on.
    var chosen: FileNode? { node(at: outline.selectedRow) }

    func outlineView(_ outline: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? FileNode)?.children?.count ?? (item == nil ? tree.nodes.count : 0)
    }
    func outlineView(_ outline: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? FileNode)?.children?[index] ?? tree.nodes[index]
    }
    func outlineView(_ outline: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileNode)?.children != nil
    }
    func outlineView(_ outline: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { outline.listRowView() }
    func outlineView(_ outline: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let cell = outline.makeView(withIdentifier: FileRowCell.id, owner: nil) as? FileRowCell ?? FileRowCell()
        cell.show(
            node.name,
            icon: app.fileIcons.image(
                node.name, folder: node.children != nil, expanded: outline.isItemExpanded(node)),
            badge: nil, dimmed: false, size: tree.size(of: node.path).map { DesignKit.bytes($0, file: true) })
        return cell
    }
    func outlineViewItemDidExpand(_ note: Notification) { reloadRow(of: note) }
    func outlineViewItemDidCollapse(_ note: Notification) { reloadRow(of: note) }
    /// Draws the folder's row again, because themes may draw open folders differently.
    private func reloadRow(of note: Notification) {
        let row = outline.row(forItem: note.userInfo?["NSObject"])
        if row >= 0 { outline.reloadData(forRowIndexes: [row], columnIndexes: [0]) }
    }

    // MARK: choosing

    @objc private func clicked() { choose(node(at: outline.clickedRow)) }
    private func openChosen() { choose(chosen) }

    /// A file opens in a tab; a folder opens here, or closes.
    private func choose(_ node: FileNode?) {
        guard let node else { return }
        guard node.children != nil else { return open(node) }
        if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
    }

    /// Quick Look, once it is open, follows the chosen row.
    func outlineViewSelectionDidChange(_ note: Notification) {
        if isLooking { QLPreviewPanel.shared().reloadData() }
    }
    var isLooking: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        // Quick Look asks the responder chain on the main thread; its informal protocol isn't annotated.
        MainActor.assumeIsolated { quickLook.control(panel) }
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        // On the main thread, as above.
        MainActor.assumeIsolated { quickLook.control(panel, false) }
    }
}
