// A screen's open web pages in the sidebar: what the tree is built from, and what their rows follow.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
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
            return Values(pages, pages.keys.sorted().map { SidebarCell.drivers(on: $0, app) })
        } changed: { [weak self] _ in
            self?.refresh()
        }
        // What a page says of itself changes its own rows: it weighs something else as it comes on screen, goes and
        // works, and each time every row of the list was drawn up again.
        var shown = app.workbench.pageLooks
        track(owner: self, now: false) { [app] in
            app.workbench.pageLooks
        } changed: { [weak self] looks in
            let changed = Set(looks.keys).union(shown.keys).filter { looks[$0] != shown[$0] }
            shown = looks
            self?.rows(ofPages: changed).forEach { self?.refreshCell($0) }
        }
    }

    /// The rows of these pages, by their tabs, and the rows that fold them.
    private func rows(ofPages tabs: Set<String>) -> Set<Node> {
        let rows = index.byKey.values.filter {
            if case .page(_, let tab) = $0.kind { tabs.contains(tab) } else { false }
        }
        return Set(rows + rows.compactMap { outline.parent(forItem: $0) as? Node })
    }
}
