// The diff view's table: its rows and cells, built off the main thread.
import AppKit
import Core
import DesignKit
import KelpKit

extension DiffViewController {
    /// Builds the table's rows and changed words off the main thread, because a big diff is a lot of rows.
    func buildRows(
        _ fileDiffs: [FileDiff], _ cm: [DiffComment], sideBySide: Bool, locks: LockDiffs
    ) async -> ([ReviewRow], [String: NSRange]) {
        let one = single != nil, open = opened
        return await Task.detached {
            (
                DiffRows.reviewRows(
                    fileDiffs, comments: cm, sideBySide: sideBySide, hideFileRows: one, opened: open, locks: locks),
                DiffRows.changedWords(fileDiffs)
            )
        }.value
    }

    func rebuildRows() {
        loads.builds += 1
        let generation = loads.builds, currentDiffs = diffs, cm = notes.saved, layout = sideBySide
        Task {
            let built = await buildRows(currentDiffs, cm, sideBySide: layout, locks: locks)
            guard generation == loads.builds else { return }
            if fadesNextLoad { table.crossfade(Motion.base) }
            fadesNextLoad = false
            (allRows, words) = built
            placeRows()
            reloadKeepingDraft()
            if !find.needle.isEmpty { search(find.needle, step: false) }
        }
    }

    /// Whether the hunks shown come from the staged diff (so they offer Unstage) or the unstaged diff (so they offer
    /// Stage). It is nil where they come from neither and git can't take them as they are. The uncommitted diff
    /// (against HEAD) counts as the unstaged diff for a file with nothing staged, and as the staged diff for a file
    /// with nothing left unstaged.
    func hunksStaged(_ file: Int) -> Bool? {
        if hidesSpace { return nil }
        if let single {
            return single.commit == nil && (single.source == .unstaged || single.source == .staged)
                ? single.source == .staged : nil
        }
        switch sourcePicked {
        case .unstaged: return false
        case .staged: return true
        case .uncommitted:
            guard diffs.indices.contains(file) else { return nil }
            guard let change = changes.first(where: { $0.path == diffs[file].path }), change.staged else {
                return false
            }
            return change.unstaged ? nil : true
        default: return nil
        }
    }

    /// The URI for one file of the review in a tab of its own, which has room for the whole file's changes. Nil for
    /// the agent's last turn.
    private func alone(_ path: String) -> String? {
        guard single == nil, let wid = worktreeId else { return nil }
        switch sourcePicked {
        case .commit: return DiffTab.uri(wid, file: path, commit: commitHash ?? "HEAD")
        case .turn, .tidy: return nil
        default: return DiffTab.uri(wid, file: path, source: sourcePicked)
        }
    }
}

extension DiffViewController {
    // MARK: table
    func numberOfRows(in table: NSTableView) -> Int { rows.count }

    func tableView(_ table: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView = DiffLineRowView()   // a line shows a "+" under the pointer, for a comment on it
        rowView.isPicture = picturePath(row) != nil
        rowView.isPackage = !rowView.isPicture && wholeRow(row) != nil
        let takesComment = shownLine(row) != nil || wholeRow(row) != nil
        rowView.onPlus = takesComment && worktreeId != nil ? { [weak self] in self?.openDraft(at: row) } : nil
        return rowView
    }

    func tableView(_ table: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        let app = self.app
        let id = col?.identifier.rawValue ?? ""
        let first = id == "t" || id == "l" || col == nil   // nil is a hunk header, one view across the row
        switch rows[row] {
        case .draft: return draftCard()
        case .comment(let comment): return commentRow(comment)
        case .diff(let diffRow):
            switch diffRow {
            case .file(let path, let added, let removed): return bandRow(row, path, added: added, removed: removed)
            case .picture(let file): return pictureRow(file)
            case .lock(let file, let lockLine): return lockRow(file, lockLine)
            case .binary(let path):
                return NSTextField.label(
                    first ? String(localized: "Binary file \(path) not shown") : "", font: font,
                    color: .secondaryLabelColor, truncation: .byClipping)
            case .tooLarge(let path):
                let said = NSTextField.label(
                    first ? String(localized: "\(path) is too large to show here") : "", font: font,
                    color: .secondaryLabelColor, truncation: .byClipping)
                guard first, let uri = alone(path) else { return said }
                let open = TextButton(String(localized: "Open Changes")) { app.workbench.open(uri) }
                let stack = NSStackView(views: [said, open])
                stack.spacing = 8
                return stack
            case .gap(let file, let from, let count, let context):
                return first ? gapRow(file: file, from: from, lines: count, context: context) : noNumber()
            case .hunk(let file, let hunk, let header):
                return first ? hunkRow(file: file, hunk: hunk, header: header) : noNumber()
            case .line(let file, let line):
                switch id {
                case "nn": return number(line.newLine ?? line.oldLine, kind: line.kind)   // a removed line's old one
                default: return codeCell(line, file: file, column: "t")
                }
            case .pair(let file, let left, let right):
                switch id {
                case "on": return left.map { number($0.oldLine, kind: $0.kind) } ?? filler()
                case "nn": return right.map { number($0.newLine, kind: $0.kind) } ?? filler()
                case "l": return left.map { codeCell($0, file: file, column: "l") } ?? filler()
                default: return right.map { codeCell($0, file: file, column: "r") } ?? filler()
                }
            }
        }
    }

    /// A hunk's header spans both sides, with its buttons at the row's end, rather than ending halfway in an empty
    /// strip. A hunk's header and a file's band run across the whole row.
    func tableView(_ t: NSTableView, isGroupRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        switch rows[row] {
        case .diff(.hunk), .diff(.file), .diff(.picture), .diff(.lock), .draft, .comment: return true
        default: return false
        }
    }
    func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat { height(of: row) }
}
