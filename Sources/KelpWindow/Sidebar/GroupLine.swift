import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

/// A group's grey line beside its name, or beside the name of the chat that is alone in it. It shows what only its
/// branch holds, and, when no agent is on the group, what's open there (a row with nothing under it read as an empty
/// one). Its hover card names the branch.
extension SidebarCell {
    func showGroupLine(_ worktree: Worktree, onBranch: Bool) {
        var parts: [String] = []
        let work = onBranch ? app.gitState.ownWork(worktree.id) : nil, held = (work?.commits ?? 0) + (work?.files ?? 0)
        if let work, work.commits > 0 { parts.append(String(localized: "\(work.commits) commits")) }
        if let work, work.files > 0 { parts.append(String(localized: "\(work.files) files")) }
        // Its open files and pages have rows of their own, so a group with nothing else under it still says what's
        // open.
        let chats =
            node.aloneIn != nil
            || node.children.contains {
                switch $0.kind {
                case .files, .pages: false
                default: true
                }
            }
        if !chats, node.hidden.isEmpty { parts += openWords(worktree.id) }
        detail.stringValue = parts.joined(separator: " · ")
        detail.isHidden = parts.isEmpty
        detail.toolTip =
            held > 0
            ? String(
                localized:
                    "Only on \(worktree.branch): commits no other branch or remote has, and files not committed. Closing it asks first."
            ) : nil
        // Remove doesn't show on the group on screen, because an empty group goes by itself when the screen moves on.
        remove.isHidden =
            !(work != nil && held == 0 && !chats && node.hidden.isEmpty
            && app.workbench.workspaceId != worktree.id)
    }

    /// The tabs of a group that has no agent's row to show, as in "Terminal · 1 more". Its files and pages are on
    /// their own rows.
    private func openWords(_ id: String) -> [String] {
        var terminals = 0, other = 0
        for tab in app.workbench.layouts[id].allTabs {
            switch TabURI.scheme(tab.uri) {
            case "session": terminals += 1
            case "file": break
            case _ where app.extensions.tabProvider(for: tab.uri)?.isPage == true: break
            default: other += 1
            }
        }
        return [
            terminals == 1 ? String(localized: "Terminal") : nil,
            terminals > 1 ? String(localized: "\(terminals) terminals") : nil,
            other > 0 ? String(localized: "\(other) more") : nil
        ].compactMap { $0 }
    }
}

extension SidebarController.Node {
    /// The group whose only chat this row is.
    var aloneIn: String? { if case .agent = kind { workspace } else { nil } }
}

extension SidebarController {
    /// Follows what the rows draw from the app's own state: the bell of a mute and a project's colour.
    func followRowLooks() {
        track(owner: self) { [app] in
            app.arrangement.mutes
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
        track(owner: self) { [app] in
            app.arrangement.projectLook
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
    }

    /// Makes the rows follow what a group's line says: what only its branch holds, and, when no agent is on it, what's
    /// open there.
    func followGroupLines() {
        track(owner: self) { [app] in
            app.worktrees.map {
                let work = app.gitState.ownWork($0.id)
                return [work?.commits ?? -1, work?.files ?? -1, app.workbench.layouts[$0.id].allTabs.count]
            }
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
    }
}
