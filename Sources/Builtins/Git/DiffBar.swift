import AppKit
import Core
import DesignKit
import KelpKit

/// The bar's two menus, "3 files" and "⋯", and what leaves the bar while a chat is beside the diff.
extension DiffViewController {
    /// The files under "3 files", each with its folder and counts. A click goes to its band. A viewed one is grey, as
    /// its band is.
    func fileItems(_ menu: NSMenu) {
        while menu.numberOfItems > 1 { menu.removeItem(at: 1) }   // the first is the pull-down's title
        for diff in diffs {
            let path = diff.path as NSString, folder = path.deletingLastPathComponent
            let item = menu.add(path.lastPathComponent) { [weak self] in self?.scroll(toFile: diff.path) }
            let color = viewed.has(diff) ? NSColor.secondaryLabelColor : .labelColor
            let title = NSMutableAttributedString(
                string: path.lastPathComponent, attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: color]
            )
            title.append(
                NSAttributedString(
                    string: folder.isEmpty ? "  " : "  \(folder)  ",
                    attributes: [.font: NSFont.ui(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor]))
            title.append(GitFolders.changes(added: diff.additions, removed: diff.deletions))
            item.attributedTitle = title
        }
    }

    /// Says how many files there are and what they add up to. The chips are gone with an empty diff.
    func showCounts() {
        filesPop.isHidden = diffs.isEmpty
        counts.isHidden = diffs.isEmpty
        filesPop.item(at: 0)?.title = String(localized: "\(diffs.count) files")
        filesPop.toolTip = filesTip()
        counts.attributedStringValue = GitFolders.changes(
            added: diffs.reduce(0) { $0 + $1.additions }, removed: diffs.reduce(0) { $0 + $1.deletions })
        placeCommentButtons()
    }

    @objc func showMore() { moreButton.popUpMenuBelow(moreMenu()) }

    func moreMenu() -> NSMenu {
        let menu = NSMenu()
        let previous = menu.add(String(localized: "Previous Change")) { [weak self] in self?.prevChange() }
        let next = menu.add(String(localized: "Next Change")) { [weak self] in self?.nextChange() }
        app.extensions.showKey("git.previousChange", on: previous)
        app.extensions.showKey("git.nextChange", on: next)
        menu.addItem(.separator())
        menu.add(String(localized: "Hide Whitespace Changes")) { [weak self] in self?.flipSpace() }
            .state = hidesSpace ? .on : .off
        return menu
    }

    /// Whether a chat on screen takes the user's comments into its field, so the diff offers no way of its own to send
    /// them.
    var hasField: Bool { app.reviewComments.hasField(worktreeId) }

    /// A reviewer's findings are still picked and sent from here, whatever is beside.
    func placeCommentButtons() {
        commentButton.isHidden = hasField
        sendButton.isHidden = hasField && !notes.saved.contains { $0.state == .open && $0.author != nil }
    }

    /// Follows the chats beside the diff, and the comments they send.
    func followComments() {
        track(owner: self, now: false) { [weak self] in
            self?.hasField ?? false
        } changed: { [weak self] _ in
            self?.placeCommentButtons()
            self?.remeasure()
            self?.reloadKeepingDraft()
        }
        track(owner: self, now: false) { [weak self, app] in
            self?.worktreeId.flatMap { app.reviewComments.all[$0] }
        } changed: { [weak self] all in
            guard let self, single == nil, let all, all.filter({ $0.isOn(self.shownCommit) }) != notes.saved else {
                return
            }
            reload()
        }
    }
}
