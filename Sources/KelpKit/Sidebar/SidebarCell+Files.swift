// A screen's open files: the row that folds them ("3 open files") and a row for each file.
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension SidebarCell {
    /// The name a file's row shows: the file's own name, without its folder.
    static func fileName(_ uri: String) -> String { (TabURI.filePath(uri).path as NSString).lastPathComponent }

    /// Lays out the row that folds a screen's files: their icon, how many, and the chevron that says whether they show.
    func layoutFiles() {
        icon.image = .symbol("doc.on.doc")
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = ink(.dim)
        fillSlot(icon)
        chevron.symbolConfiguration = .chrome(Metrics.iconSmall)
        chevron.contentTintColor = ink(.faint)
        layout(row: [slot, title, chevron])
    }

    /// Lays out a file's row: its icon, which turns into ✕ under the pointer, its name, and its marks.
    func layoutFile() {
        icon.image = .symbol("doc")
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = ink(.dim)
        fillSlot(icon)
        action.image = .symbol("xmark", String(localized: "Close File"))
        action.toolTip = String(localized: "Close File")
        layout(row: [slot, title, trailing])
    }

    func showFiles() {
        let count = node.children.count, open = owner?.isCollapsed(node) == false
        title.stringValue = String(localized: "\(count) open files")
        paint(ink(.dim))
        chevron.image = .symbol(open ? "chevron.down" : "chevron.right")
        say([title.stringValue, open ? String(localized: "Expanded") : String(localized: "Collapsed")])
    }

    /// A file's name in full ink, then a dot while it has unsaved changes and its git letter (M, A, U…) in grey.
    func showFile(_ uri: String, on screen: String) {
        let path = TabURI.filePath(uri).path
        title.stringValue = Self.fileName(uri)
        paint(ink(.full))
        let edited = app.workbench.editedFiles.contains { TabURI.filePath($0.uri).path == path }
        let letter = gitLetter(path, on: screen)
        let marks = NSMutableAttributedString()
        if edited { marks.append(.init(string: "●", attributes: [.font: ink.font, .foregroundColor: ink(.full)])) }
        if let letter {
            marks.append(
                .init(
                    string: (edited ? " " : "") + letter, attributes: [.font: ink.font, .foregroundColor: ink(.faint)]))
        }
        trailing.attributedStringValue = marks
        let folder = app.gitFolder(of: screen)?.path
        toolTip = folder.map { path.hasPrefix($0 + "/") ? String(path.dropFirst($0.count + 1)) : path } ?? path
        say([title.stringValue, edited ? String(localized: "Edited") : nil, toolTip])
    }

    /// The file's git status as one letter: M changed, A added, D deleted, R renamed, U not tracked yet.
    private func gitLetter(_ path: String, on screen: String) -> String? {
        guard let folder = app.gitFolder(of: screen), path.hasPrefix(folder.path + "/") else { return nil }
        let relative = String(path.dropFirst(folder.path.count + 1))
        guard let change = app.latest(GitEvent.self, folder.id)?.changes?.first(where: { $0.path == relative })
        else { return nil }
        if change.index == "?" { return "U" }
        return change.index != "." ? change.index : change.worktree
    }
}
