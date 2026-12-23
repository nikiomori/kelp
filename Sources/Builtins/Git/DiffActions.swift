import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// Staging, discarding and commenting on what the diff shows.
extension DiffViewController {
    // MARK: actions
    /// The hunk a button stands for, found by what identifies it (file and "@@" header) when it's clicked, because
    /// indices go stale as soon as the diff reloads.
    private func hunk(_ button: NSButton) -> (path: String, index: Int, hunk: Hunk)? {
        let fileIndex = button.tag / 10000, hunkIndex = button.tag % 10000
        guard diffs.indices.contains(fileIndex), diffs[fileIndex].hunks.indices.contains(hunkIndex) else { return nil }
        return (diffs[fileIndex].path, hunkIndex, diffs[fileIndex].hunks[hunkIndex])
    }

    @objc func hunkAction(_ button: NSButton) {
        guard let wid = worktreeId, let (path, i, h) = hunk(button) else { return }
        let staged = hunksStaged(button.tag / 10000) == true
        Task {
            await app.call(
                GitHunk(id: wid, file: path, hunk: i, reverse: staged, header: h.header, fingerprint: h.fingerprint))
            await load()
            // Source Control and the badges update now, not on the next file event.
            app.watchAgain(.git, app.gitKey(wid))
        }
    }
    /// Discards a hunk at once; the banner's Undo brings it back.
    @objc func discardHunk(_ button: NSButton) {
        guard let wid = worktreeId, let (path, _, shown) = hunk(button) else { return }
        Task {
            // The lines shown are sent, not only the header, so a line an agent rewrote in place since is never thrown
            // away unseen.
            await discardWithUndo(
                app,
                {
                    GitDiscardHunk(
                        id: wid, file: path, hunk: 0, header: shown.header, fingerprint: shown.fingerprint, undo: $0)
                },
                saying: String(localized: "Discarded a change in \((path as NSString).lastPathComponent)"),
                worktree: wid
            ) { await self.load() }
            fadesNextLoad = true
            await load()
        }
    }
    // MARK: menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === reviewPop.menu { return reviewItems(menu) }
        if menu === filesPop.menu { return fileItems(menu) }
        lineMenu(menu, row: table.clickedRow)
    }

    /// Offers Stage or Unstage, depending on how the file stands. A commit's or a turn's diff has nothing to stage.
    func fileMenu(_ menu: NSMenu, row: Int) {
        menu.removeAllItems()
        let live = single?.commit == nil && sourcePicked.isLive
        guard live, let wid = worktreeId, diffs.indices.contains(row) else { return }
        let path = diffs[row].path
        guard let change = changes.first(where: { $0.path == path }) else { return }
        if change.unstaged || !change.staged {
            menu.add(String(localized: "Stage")) { [weak self] in self?.fileOp(GitStage(id: wid, files: [path])) }
        }
        if change.staged {
            menu.add(String(localized: "Unstage")) { [weak self] in self?.fileOp(GitUnstage(id: wid, files: [path])) }
        }
        menu.addItem(.separator())
        menu.add(String(localized: "Open File")) { [weak self] in self?.openLine(path, nil) }
        menu.add(String(localized: "Copy Path")) {
            copyText(path)
        }
    }
    func openLine(_ path: String, _ line: Int?) {
        guard let root = app.worktree(worktreeId)?.path else { return }
        app.workbench.open(TabURI.file(root + "/" + path, line: line))
    }
    /// Asks the daemon for `method`, then shows the diff again.
    func fileOp<M: RPCMethod>(_ method: M) {
        Task {
            await app.call(method)
            await load()
        }
    }

    /// The menu of a row: a comment's next state, or what can be done with a file or a line of the diff. The other rows
    /// have no menu.
    func lineMenu(_ menu: NSMenu, row: Int) {
        menu.removeAllItems()
        guard rows.indices.contains(row) else { return }
        if case .diff(.file(let path, _, _)) = rows[row], let file = diffs.firstIndex(where: { $0.path == path }) {
            return fileMenu(menu, row: file)
        }
        if let (path, line) = shownLine(row) { return lineItems(menu, row, path, line) }
        if let (path, _, _) = wholeRow(row) {
            menu.add(String(localized: "Add Comment…")) { [weak self] in self?.openDraft(at: row) }
            menu.add(String(localized: "Open File")) { [weak self] in self?.openLine(path, nil) }
            return
        }
        guard case .comment(let comment) = rows[row] else { return }
        func state(_ title: String, _ s: String) {
            menu.add(title) { [weak self] in self?.fileOp(CommentSetState(id: comment.id, state: s)) }
        }
        if comment.state != .resolved { state(String(localized: "Mark Resolved"), "resolved") }
        if comment.state != .open { state(String(localized: "Reopen"), "open") }
    }

    /// Gives the selected lines a comment card under them (`DiffDraft`).
    @objc func addComment() {
        guard worktreeId != nil else { return }
        openDraft()
    }

    /// The file and the line a row of the diff shows, taking the new side's line when it has both.
    func shownLine(_ row: Int) -> (String, DiffLine)? {
        guard case .diff(let diffRow) = rows[row] else { return nil }
        switch diffRow {
        case .line(let file, let line): return (diffs[file].path, line)
        case .pair(let file, let removed, let added): return (added ?? removed).map { (diffs[file].path, $0) }
        default: return nil
        }
    }
    private func lineItems(_ menu: NSMenu, _ row: Int, _ path: String, _ line: DiffLine) {
        menu.add(String(localized: "Add Comment…")) { [weak self] in
            guard let self else { return }
            if !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
            addComment()
        }
        let send = menu.add(String(localized: "Send to Agent")) { [weak self] in
            guard let self else { return }
            if !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
            sendSelectionToAgent()
        }
        app.extensions.showKey("editor.sendToAgent", on: send)
        if let number = line.newLine {
            menu.add(String(localized: "Open File at Line")) { [weak self] in self?.openLine(path, number) }
        }
        menu.add(String(localized: "Copy Line")) {
            copyText(line.text)
        }
    }
    /// Types the selected lines into the agent's prompt as "path:44-45", as the editor's Send to Agent does, without
    /// pressing Return. Returns false when no line is selected.
    @discardableResult func sendSelectionToAgent() -> Bool {
        guard let root = app.worktree(worktreeId)?.path,
            let (file, lines, note) = Self.agentLines(table.selectedRowIndexes.compactMap { shownLine($0) })
        else { return false }
        FileActions(app).sendToAgent(root + "/" + file, lines: lines, note: note)
        return true
    }

    /// What a selection names for an agent: the first selected file, its lines by the numbers the file has now (the
    /// new side), and a note naming the removed ones among them by the numbers they had before, which the file no
    /// longer has. Typed as one line, it waits for Return. nil when nothing is selected.
    static func agentLines(_ shown: [(String, DiffLine)]) -> (String, ClosedRange<Int>?, note: String)? {
        guard let file = shown.first?.0 else { return nil }
        let lines = shown.filter { $0.0 == file }.map(\.1)
        let range = { (numbers: [Int]) in numbers.min().flatMap { first in numbers.max().map { first...$0 } } }
        let now = range(lines.compactMap(\.newLine))
        let removed = range(lines.filter { $0.newLine == nil }.compactMap(\.oldLine))
        guard now != nil || removed != nil else { return nil }
        let note = removed.map { r in
            let which = r.count == 1 ? "line \(r.lowerBound)" : "lines \(r.lowerBound)-\(r.upperBound)"
            return " (\(now == nil ? "" : "and ")removed \(which) of the file before this change)"
        }
        return (file, now, note ?? "")
    }

    /// The agent that findings go to (`FileActions.pickAgent`). It is never a reviewer, because findings go to the
    /// agent that wrote the code.
    func pickAgentSession(_ wid: String) async -> String? {
        guard !FileActions(app).agents(in: wid).isEmpty else {
            status.stringValue = String(localized: "No running agent in this worktree")
            return nil
        }
        return await FileActions(app).pickAgent(in: wid)?.id
    }
}
