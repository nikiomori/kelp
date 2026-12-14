// Source Control's outline: the changes and graph trees, their rows and cells, and what a click opens.
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

extension SourceControlController {
    // MARK: tree

    func rebuild() {
        rebuildChanges()
        rebuildGraph()
    }

    /// Sections fold through `collapsed`, not through the outline's own expansion state, which goes stale across
    /// reloads (a click then "expanded" a section that was already open).
    func rebuildChanges() {
        // A row that comes or goes fades, and the rows around it move, also when an agent changed the file. The user's
        // own staging and discarding moves the rows however many there are.
        let staged = stagingPlaces()
        var places = outline.rowPlaces(changeKey)
        if clearing {
            clearing = false
            places = [:]
            outline.crossfade(Motion.base)
        }
        let before = Self.flat(roots)   // the nodes that are kept get filled again below
        var rows = Rows(changeNodes)
        var out: [Node] = []
        func section(_ section: Section, _ files: [FileChange]) {
            guard !files.isEmpty else { return }
            let node = rows.node("s \(section.rawValue)", .section(section))
            node.files = files
            node.children =
                collapsed.contains(section.rawValue)
                ? []
                : files.map { file in
                    let plan = section == .merge ? nil : worktreeId.flatMap { plans[$0]?.number(of: file.path) }
                    return rows.node(
                        "\(section.rawValue) \(file.path)", .file(file, section),
                        look: .file(file, shared: shared[file.path] ?? [], commit: plan))
                }
            out.append(node)
        }
        if let repos {
            out = repoSections(repos, &rows)
        } else {
            let grouped = changes.grouped
            section(.merge, grouped.merge)
            section(.staged, grouped.staged)
            section(.changes, grouped.changes)
        }
        if changes.isEmpty, info != nil { out.append(rows.note(String(localized: "No changes"))) }
        if changes.count >= FileChange.limit {
            out.append(rows.note(String(localized: "Showing the first \(FileChange.limit) changes")))
        }
        changeNodes = rows.kept
        roots = out
        let was = Set(before.map(Self.rowName)), now = Set(Self.flat(out).map(Self.rowName))
        let came = now.subtracting(was), gone = was.subtracting(now)
        let moves = outline.movesFor(came: came.count, gone: gone.count, from: places)
        outline.reloadSettling(from: places, came: came, gone: gone, changeKey) {
            _ = show(outline, was: before, rows.redrawn)
        }
        let shown = outline.numberOfRows
        changesRows = shown > 0 ? outline.rect(ofRow: shown - 1).maxY : 0
        fitChanges(moving: moves || !staged.isEmpty)
        if !moves { slideStaged(from: staged) }
    }

    /// A change row's name across rebuilds. A file keeps its path when it's staged, so its row travels to its new
    /// section.
    private static func rowName(_ node: Node) -> String {
        switch node.kind {
        case .section(let section): "s \(section.rawValue)"
        case .repo(let name): "r \(name)"
        case .file(let file, _): file.path
        case .note(let text): "n \(text)"
        case .commit, .commitFile: ""
        }
    }
    private func changeKey(_ row: Int) -> String? { (outline.item(atRow: row) as? Node).map(Self.rowName) }

    /// With `settling` (a commit's files opened or closed by a click), the graph fades into its new rows, and when a
    /// few come or go the commits under them travel, as a fold of the changes does.
    func rebuildGraph(settling: Bool = false) {
        let rowPlaces = settling ? graphOutline.rowPlaces(graphKey) : [:]
        if settling, view.window != nil { graphOutline.crossfade(Motion.base) }
        readPlaces()
        readEnds()
        let before = Self.flat(graphRoots)
        var rows = Rows(graphNodes)
        let out = commits.indices.map { index in
            let commit = commits[index], hash = commit.hash
            let look = Node.Look.commit(
                commit, head: hash.hasPrefix(info?.head ?? "\u{0}"), pushed: pushed(hash),
                place: standing[hash] ?? .branch, lands: landing[hash], arrives: arriving[hash],
                ends: endLines[hash] ?? [])
            let node = rows.node(hash, .commit(index), look: look)
            node.children =
                openCommits.contains(hash)
                ? (commitFiles[hash] ?? []).map {
                    rows.node("\(hash) \($0.path)", .commitFile(hash, $0), look: .commitFile($0, lines: commit.below))
                } : []
            return node
        }
        graphNodes = rows.kept
        graphRoots = out
        let was = Set(before.compactMap(graphName)), now = Set(Self.flat(out).compactMap(graphName))
        var redrawn = false
        graphOutline.reloadSettling(from: rowPlaces, came: now.subtracting(was), gone: was.subtracting(now), graphKey) {
            redrawn = show(graphOutline, was: before, rows.redrawn)
        }
        if redrawn { card.close() }   // the card's row was drawn again
        layoutGraph()
    }

    /// Reads where each commit stands to the branch checked out (`Git.places`): a pull brings it from the upstream's
    /// remote, or it is another branch's. The remote branches' labels get a cloud.
    private func readPlaces() {
        let split = Git.places(commits, head: info?.head ?? "", upstream: info?.upstream)
        let remote = String(info?.upstream?.prefix { $0 != "/" } ?? "")
        standing = Dictionary(uniqueKeysWithValues: split.incoming.map { ($0, CommitPlace.incoming(from: remote)) })
        for hash in split.elsewhere { standing[hash] = .elsewhere }
        remoteRefs = Set(info?.remote ?? [])
        card.remotes = remoteRefs
    }

    /// Shows the outline after a rebuild and returns whether any row was drawn again. When the rows are the same and
    /// in the same order, only those whose look changed are drawn again (and the sections and notes, which say
    /// little). Otherwise the outline loads again, and the cells it set aside come back for new rows.
    private func show(_ outline: NSOutlineView, was before: [Node], _ redrawn: [Node]) -> Bool {
        guard before.elementsEqual(Self.flat(roots(of: outline)), by: ===) else {
            outline.reloadData()
            outline.expandItem(nil, expandChildren: true)
            return true
        }
        let rows = IndexSet(redrawn.map { outline.row(forItem: $0) }.filter { $0 >= 0 })
        if !rows.isEmpty {
            outline.reloadData(forRowIndexes: rows, columnIndexes: [0])
            // A commit that got or lost its line of branches, or of words for a cut line, is as tall as it now shows.
            NSAnimationContext.still { outline.noteHeightOfRows(withIndexesChanged: rows) }
        }
        return !rows.isEmpty
    }

    /// The rows in order, with every node that has children open (folding is up to `collapsed`).
    private static func flat(_ nodes: [Node]) -> [Node] { nodes.flatMap { [$0] + flat($0.children) } }

    /// A rebuild's nodes: the nodes of the previous rebuild kept by key, and the ones whose rows must be drawn again.
    struct Rows {
        private let last: [String: Node]
        private(set) var kept: [String: Node] = [:], redrawn: [Node] = []
        init(_ last: [String: Node]) { self.last = last }
        /// When `look` is nil, the node is drawn again on every rebuild.
        mutating func node(_ key: String, _ kind: Node.Kind, look: Node.Look? = nil) -> Node {
            let node = last[key] ?? Node(kind)
            if look == nil || node.look != look || last[key] == nil { redrawn.append(node) }
            node.kind = kind
            node.look = look
            kept[key] = node
            return node
        }
        mutating func note(_ text: String) -> Node { node("n \(text)", .note(text)) }
    }

    func toggle(_ section: Section) {
        if collapsed.contains(section.rawValue) {
            collapsed.remove(section.rawValue)
        } else {
            collapsed.insert(section.rawValue)
        }
        turning = section
        // What folds isn't moved row by row. It fades into what's there next, as a panel does, rather than at once.
        if view.window != nil { (section == .graph ? view : outline).crossfade(Motion.base) }
        if section == .graph { layoutGraph() } else { rebuildChanges() }
        // The outline asks for the cell when it lays out, so `turning` is cleared after that.
        DispatchQueue.main.async { [weak self] in self?.turning = nil }
    }

    private func roots(of outline: NSOutlineView) -> [Node] { outline === graphOutline ? graphRoots : roots }
    func outlineView(_ outline: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots(of: outline).count
    }
    func outlineView(_ outline: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots(of: outline)[index]
    }
    func outlineView(_ outline: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? Node)?.children.isEmpty ?? true)
    }
    func outlineView(_ outline: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { false }
    func outlineView(_ outline: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        switch (item as? Node)?.kind {
        case .section?, .note?, .repo?: TextSize.of(Metrics.rowSection)
        case .commit(let index)?:
            commits.indices.contains(index)
                ? CommitCell.height(
                    commits[index].refs, remotes: remoteRefs, ends: endLines[commits[index].hash]?.count ?? 0)
                : CommitCell.lineHeight
        default: TextSize.of(Metrics.row)
        }
    }
    func outlineView(_ outline: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        if case .note? = (item as? Node)?.kind { return false }
        return true
    }
    func outlineView(_ outline: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { outline.listRowView() }
    /// A changed file drags out as itself: into a terminal (an agent's prompt), an editor pane, Finder or another app.
    /// So does a file under a commit, unless that commit or a change not yet committed deleted it: then there's none.
    func outlineView(_ outline: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        let file: FileChange? =
            switch (item as? Node)?.kind {
            case .file(let change, _)?: change
            case .commitFile(_, let c)? where c.index != "D": changes.first { $0.path == c.path } ?? c
            default: nil
            }
        guard let file, let root = app.worktree(worktreeId)?.path else { return nil }
        let gone = file.worktree == "D" || (file.index == "D" && file.worktree == ".")
        return gone ? nil : URL(fileURLWithPath: root).appendingPathComponent(file.path) as NSURL
    }

    func outlineView(_ outline: NSOutlineView, viewFor tc: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        // Each kind has its cell: one the outline set aside when its row went, else a new one. `show` sets everything
        // the cell shows.
        switch node.kind {
        case .section(let section):
            let cell = outline.makeView(withIdentifier: SectionCell.id, owner: nil) as? SectionCell ?? SectionCell()
            // The first section shows what isn't committed yet ("+120 −30"), because the header's room is for the
            // quick actions.
            let first = node === roots.first && !stats.isHidden
            cell.show(
                title: loc(section.rawValue), count: node.files.count, expanded: !collapsed.contains(section.rawValue),
                actions: sectionActions(section, node), detail: first ? stats.attributedStringValue : nil)
            cell.toolTip = first ? stats.toolTip : nil
            if turning == section { cell.turn() }
            cell.onPress = { [weak self] in self?.toggle(section) }
            return cell
        case .file(let file, let section):
            let cell = outline.makeView(withIdentifier: FileCell.id, owner: nil) as? FileCell ?? FileCell()
            cell.show(
                file, icon: app.fileIcons.image((file.path as NSString).lastPathComponent),
                letter: Self.letter(file, section),
                indent: SectionCell.indent, actions: fileActions(file, section), shared: shared[file.path] ?? [],
                commit: section == .merge ? nil : worktreeId.flatMap { plans[$0]?.number(of: file.path) },
                // Under its repository's row, a file's folder starts inside the repository.
                inside: repos == nil ? nil : Self.repo(of: file.path))
            return cell
        case .commit(let index):
            if more, !loadingMore, index >= commits.count - 30 { loadMore() }
            return commitCell(outline, commits[index])
        case .commitFile(let hash, let fileChange):
            let commit = commits.first { $0.hash == hash }
            let width = commit.map(Self.graphWidth) ?? GraphView.width(lanes: 1)
            let cell = outline.makeView(withIdentifier: FileCell.id, owner: nil) as? FileCell ?? FileCell()
            cell.show(
                fileChange, icon: app.fileIcons.image((fileChange.path as NSString).lastPathComponent),
                letter: Self.letter(fileChange, .graph), indent: width + Metrics.gapWide, actions: [],
                through: (commit?.below ?? [], width))
            return cell
        case .note(let text):
            let cell = outline.makeView(withIdentifier: NoteCell.id, owner: nil) as? NoteCell ?? NoteCell()
            cell.show(text)
            return cell
        case .repo(let name): return repoCell(outline, node, name)
        }
    }

    /// On the remote or not: nil with no remote branch to tell; false for all when there's no remote at all.
    private func pushed(_ hash: String) -> Bool? {
        info?.unpublished != nil ? false : info?.remote.isEmpty ?? true ? nil : !unpushed.contains(hash)
    }

    private func commitCell(_ outline: NSOutlineView, _ commit: GraphCommit) -> CommitCell {
        let cell = outline.makeView(withIdentifier: CommitCell.id, owner: nil) as? CommitCell ?? CommitCell()
        let pushed = pushed(commit.hash), place = standing[commit.hash] ?? .branch
        cell.show(
            commit, graphWidth: Self.graphWidth(commit), isHead: commit.hash.hasPrefix(info?.head ?? "\u{0}"),
            pushed: pushed, landsAfter: landing[commit.hash], arrivesAfter: arriving[commit.hash], place: place,
            remotes: remoteRefs, ends: endLines[commit.hash] ?? [])
        cell.pulse(syncing?.push == true)
        cell.onHover = { [weak self, weak cell] on in
            if let self, let cell { self.card.hover(on, commit: commit, pushed: pushed, place: place, over: cell) }
        }
        cell.onEnd = { [weak self] line, words in self?.follow(line, of: commit.hash, from: words) }
        return cell
    }

    /// As wide as the lanes this commit's row draws, not the widest point of the whole graph, because one crossing far
    /// down made every row start its subject two lanes away from its line.
    static func graphWidth(_ commit: GraphCommit) -> CGFloat {
        GraphView.width(lanes: min(commit.lanesDrawn, GraphView.maxLanes))
    }

    private func loadMore() {
        loadingMore = true
        limit += 200
        DispatchQueue.main.async { [weak self] in Task { await self?.loadGraph() } }
    }

    // MARK: clicks

    @objc func clicked(_ outline: NSOutlineView) {
        card.close()
        guard let node = outline.item(atRow: outline.actedRow) as? Node else { return }
        // ⌥-click opens a file beside, in a split (in a list ⌘ and ⇧ pick several rows).
        let split: SplitDirection? = NSApp.currentEvent?.modifierFlags.contains(.option) == true ? .right : nil
        switch node.kind {
        case .section(let section): toggle(section)
        case .repo(let name): toggleRepo(name)
        case .file(let file, let section): open(file, section, split: split)
        case .commit(let index): toggle(commit: commits[index].hash)
        case .commitFile(let hash, let fileChange):
            if let worktree = worktreeId {
                app.workbench.open(DiffTab.uri(worktree, file: fileChange.path, commit: hash), split: split)
            }
        case .note: break
        }
    }

    func toggle(commit hash: String) {
        if openCommits.contains(hash) {
            openCommits.remove(hash)
            rebuildGraph(settling: true)
            return
        }
        openCommits.insert(hash)
        guard commitFiles[hash] == nil, let wid = worktreeId else {
            rebuildGraph(settling: true)
            return
        }
        Task {
            // When a click unfolds the commit and its files can't be read, a banner says why and the commit folds back,
            // so the user can ask again.
            guard let files = await app.call(GitCommitFiles(id: wid, commit: hash)) else {
                openCommits.remove(hash)
                rebuildGraph()
                return
            }
            guard wid == worktreeId else { return }
            commitFiles[hash] = files
            rebuildGraph(settling: true)
        }
    }
}
