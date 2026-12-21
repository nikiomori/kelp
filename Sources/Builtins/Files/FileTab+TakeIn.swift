// What a file tab does when someone else (most often an agent) saves the file while it has unsaved edits here.
import AppKit
import Core
import EditorKit
import KelpKit

extension FileTab {
    /// Puts `text`, the file's new version, together with the unsaved edits, as one step for Undo. The file isn't
    /// touched: the tab stays edited. Lines both sides changed are settled in the text (`ConflictBar`), and saving
    /// waits for them (`waitsForPieces`).
    func takeIn(_ text: String) {
        guard let editor else { return }
        let mine = editor.text, base = lastSaved
        taking?.cancel()
        taking = Task { [weak self] in
            let agent = await self?.savedBy()
            let merged = await Task.detached { SameFile.merge(base: base, mine: mine, disk: text, agent: agent) }.value
            guard !Task.isCancelled, let self else { return }
            // Something was typed or saved meanwhile, so it is judged again.
            guard FileSync.same(editor.text, mine), FileSync.same(base, lastSaved) else { return apply(disk) }
            lastSaved = text
            if merged.isEmpty { return edited(editor.text) }   // the edits already hold it all
            editor.replace(merged.map { ($0.range, $0.text) })
            if MergeConflict.unsettled(in: editor.text) == 0 {
                Banner.show(
                    agent.map { String(localized: "Took in \($0)’s changes to \(title). Your edits are kept.") }
                        ?? String(localized: "Took in the changes to \(title) on disk. Your edits are kept."),
                    style: .done)
            }
        }
    }

    /// The agent whose chat edited the file just now, or nil when none is known to.
    private func savedBy() async -> String? {
        guard let (id, file) = inProject, let worktree = app.worktrees.first(where: { $0.id == id }) else { return nil }
        return FileCard.justNow(await FileCard.edits(of: file, in: worktree, app: app))
    }

    /// Whether pieces are still open, so the text can't be saved: their marker lines would get into the file. Says how
    /// many are left.
    func waitsForPieces() -> Bool {
        let left = editor.map { MergeConflict.unsettled(in: $0.text) } ?? 0
        guard left > 0 else { return false }
        let words = String(localized: "\(title) can’t be saved yet. Changes left to choose: \(left)")
        if let conflicts, !conflicts.bar.isHidden, view.window != nil {
            conflicts.say(words)   // a banner would cover the bar's buttons, which are what to press now
        } else {
            Banner.show(words)
        }
        return true
    }
}
