// What can be done to a commit in the graph: its menu (right-click and the card's ⋯), the card's buttons, a double
// click or Return on its row, ⌘C, and the same as commands in ⇧⌘P.
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// A commit's actions, in the menu's order. The menu's groups end after `endsGroup`.
enum CommitAction: String, CaseIterable {
    case open, browser, agent, checkOut, branch, cherryPick, revert, copyHash, copyMessage

    var endsGroup: Bool { self == .agent || self == .revert }

    /// The menu's words. Cherry-Pick names the branch the commit goes into.
    func title(branch: String) -> String {
        switch self {
        case .open: String(localized: "Open Changes")
        case .browser: String(localized: "Open in Browser")
        case .agent: String(localized: "Send to Agent")
        case .checkOut: String(localized: "Check Out…")
        case .branch: String(localized: "Create Branch Here…")
        case .cherryPick: String(localized: "Cherry-Pick into \(branch)")
        case .revert: String(localized: "Revert")
        case .copyHash: String(localized: "Copy Hash")
        case .copyMessage: String(localized: "Copy Message")
        }
    }

    /// The command's title in ⇧⌘P, which acts on the commit selected in the graph.
    var command: String {
        switch self {
        case .open: "Git: Open Commit Changes"
        case .browser: "Git: Open Commit in Browser"
        case .agent: "Git: Send Commit to Agent"
        case .checkOut: "Git: Check Out Commit…"
        case .branch: "Git: Create Branch at Commit…"
        case .cherryPick: "Git: Cherry-Pick Commit"
        case .revert: "Git: Revert Commit"
        case .copyHash: "Git: Copy Commit Hash"
        case .copyMessage: "Git: Copy Commit Message"
        }
    }

    /// The key the menu shows: Return opens, ⌘C copies, both on the selected row.
    var key: (String, NSEvent.ModifierFlags)? {
        switch self {
        case .open: ("\r", [])
        case .copyHash: ("c", .command)
        default: nil
        }
    }
}

/// The graph's list: Return opens the selected commit's changes and ⌘C copies its hash, as the menu shows.
final class GraphOutline: NSOutlineView {
    var onReturn: (() -> Bool)?, onCopy: (() -> Bool)?
    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        if plain, [36, 76].contains(event.keyCode), onReturn?() == true { return }
        super.keyDown(with: event)
    }
    @objc func copy(_ sender: Any?) {
        if onCopy?() != true { NSSound.beep() }
    }
}

extension SourceControlController {
    /// The commit selected in the graph, for the keys and the commands.
    var selectedCommit: GraphCommit? {
        guard case .commit(let index)? = (graphOutline.item(atRow: graphOutline.selectedRow) as? Node)?.kind,
            commits.indices.contains(index)
        else { return nil }
        return commits[index]
    }

    /// What can be done to the commits on show. An action whose sheet was answered after another workspace came on
    /// screen does nothing. The panel reads git again after one, as after any git action.
    var commitActions: CommitActions? {
        guard let wid = worktreeId else { return nil }
        return CommitActions(app: app, worktreeId: wid, info: info, commits: commits) { [weak self] method, done in
            guard let self, wid == worktreeId else { return }
            run(done: done, undo: method.undo) { _ in method }
        }
    }
    func act(_ action: CommitAction, on commit: GraphCommit) { commitActions?.act(action, on: commit) }

    /// Whether the command can act: a commit is selected in the graph of the workspace on screen, and Cherry-Pick only
    /// for a commit the branch doesn't have.
    func canAct(_ action: CommitAction) -> Bool {
        guard worktreeId == app.workbench.workspaceId, let commit = selectedCommit else { return false }
        return action != .cherryPick || commitActions?.inCurrentBranch(commit.hash) == false
    }

    /// A double click or Return on a commit opens all of its changes in one tab.
    @objc func doubleClicked(_ outline: NSOutlineView) {
        guard case .commit(let index)? = (outline.item(atRow: outline.actedRow) as? Node)?.kind else { return }
        act(.open, on: commits[index])
    }

    /// Return and ⌘C on the selected commit; false when no commit is selected, so the key goes on.
    func followGraphKeys() {
        graphOutline.doubleAction = #selector(doubleClicked(_:))
        graphOutline.onReturn = { [weak self] in
            guard let self, let commit = selectedCommit else { return false }
            act(.open, on: commit)
            return true
        }
        graphOutline.onCopy = { [weak self] in
            guard let commit = self?.selectedCommit else { return false }
            copyText(commit.hash)
            return true
        }
    }
}
