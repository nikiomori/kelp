// A screen's open web pages in the sidebar: what the tree is built from, and what their rows follow.
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension SidebarController.Node {
    /// Whether the row folds a screen's open files or pages. Such a row starts folded and isn't picked.
    var foldsTabs: Bool {
        switch kind {
        case .files, .pages: true
        default: false
        }
    }
}

extension SidebarController {
    /// The web pages open in tabs on each screen, by the screen's id (`SidebarTree.openPages`).
    static func openPages(_ app: AppModel) -> [String: [String]] {
        app.worktrees.reduce(into: [:]) { pages, worktree in
            let tabs = app.workbench.layouts[worktree.id].allTabs
                .filter { app.extensions.tabProvider(for: $0.uri)?.isPage == true }.map(\.id)
            if !tabs.isEmpty { pages[worktree.id] = tabs }
        }
    }

    /// Makes the rows follow the open pages: which there are, and what a page's row shows (its name, the agent that has
    /// it, its speaker).
    func followPages() {
        track(owner: self) { [app] in
            let pages = Self.openPages(app)
            return Values(
                pages, app.workbench.pageLooks,
                pages.keys.sorted().map { SidebarCell.drivers(on: $0, app) })
        } changed: { [weak self] _ in
            self?.refresh()
        }
    }
}
