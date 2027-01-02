// A screen's open files in the sidebar: what the tree is built from, which of their rows are open, and the click that
// folds them.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

extension SidebarController {
    /// The files open in tabs on each screen, by the screen's id (`SidebarTree.openFiles`).
    static func openFiles(_ app: AppModel) -> [String: [String]] {
        app.worktrees.reduce(into: [:]) { files, worktree in
            let uris = app.workbench.layouts[worktree.id].allTabs.map(\.uri).filter { TabURI.scheme($0) == "file" }
            if !uris.isEmpty { files[worktree.id] = uris }
        }
    }

    /// The groups chats made that have tabs open: they keep a row (`SidebarTree.withTabs`).
    static func madeWithTabs(_ app: AppModel) -> Set<String> {
        Set(app.worktrees.filter { $0.madeBy != nil && !app.workbench.layouts[$0.id].allTabs.isEmpty }.map(\.id))
    }

    /// Makes the rows follow the open files: which there are (the tree is made again), and what a file's row shows
    /// besides its name, its unsaved dot and its git letter (the rows are read again: `refresh` does only that when
    /// the tree keeps its shape).
    func followFiles() {
        track(owner: self) { [app] in
            let files = Self.openFiles(app)
            return Values(
                files, app.workbench.editedFiles.map(\.uri),
                files.keys.sorted().map { app.latest(GitEvent.self, app.gitKey($0))?.changes })
        } changed: { [weak self] _ in
            self?.refresh()
        }
    }

    /// The rows of open files and of open pages that are open, by their keys. They start folded.
    var filesOpen: Set<String> {
        get { Set(app.uiState.strings("sidebar.filesOpen")) }
        set { app.uiState["sidebar.filesOpen"] = .array(newValue.sorted().map(JSONValue.string)) }
    }

    /// A click on the row of a screen's open files or pages, or of older projects, folds or opens it (the row isn't
    /// picked, as a heading isn't).
    @objc func clicked() { chose(row: outline.clickedRow) }
    func chose(row: Int) {
        guard let node = outline.item(atRow: row) as? Node else { return }
        // The row you're on leads back to the chats from a web page.
        if app.workbench.inPlace, outline.selectedRowIndexes == [row] { open(row: node) }
        pressed(node)
    }

    /// What a click does on a row that isn't picked: it folds or opens what the row holds.
    func pressed(_ node: Node) {
        switch node.kind {
        case .files, .pages: toggle(node)
        case .older:   // the projects it folds come and go as rows of their own, so the tree is made again
            olderOpen.toggle()
            refresh()
            refreshCell(node.key)
        default: break
        }
    }
}
