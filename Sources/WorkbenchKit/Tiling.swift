import Foundation

extension WorkspaceLayout {
    /// Puts each of `tabs` in a pane of its own and the other tabs together in one more. Up to three panes go side by
    /// side in a row, and more go in rows of about equal panes (four make a 2×2 grid). `[]` puts every tab in one pane.
    /// The others are with the tab they stand `over` instead, while it is one of several `tabs`: one on its own leaves
    /// them room. They come back over it when it has company again.
    /// Panes keep their ids where they can, so tiling what is tiled already changes nothing (dragged dividers stay).
    /// The focused tab keeps the focus.
    public mutating func tile(_ tabs: [String]) {
        let all = paneTabs, was = focusedGroup?.selectedTab?.id
        guard !all.isEmpty else { return }
        let picked = all.filter { tabs.contains($0.id) }, rest = all.filter { !tabs.contains($0.id) }
        var used = Set<String>()
        func cell(_ tabRefs: [TabRef], showing shown: TabRef) -> GroupModel {
            var model = GroupModel(tabs: tabRefs, selected: shown.id)
            if let id = group(of: shown.id), used.insert(id).inserted { model.id = id }
            return model
        }
        if rest.isEmpty || !all.contains(where: { $0.id == over }) { over = nil }
        let host = picked.count > 1 ? picked.first { $0.id == over } : nil
        var cells = picked.map { tab in
            guard tab == host else { return cell([tab], showing: tab) }
            let shared = all.filter { $0 == tab || rest.contains($0) }, front = group(of: tab.id).flatMap { groups[$0] }
            return cell(
                shared, showing: shared.first { $0.id == was } ?? shared.first { $0 == front?.selectedTab } ?? tab)
        }
        if !rest.isEmpty, host == nil {
            let shown =
                rest.first { $0.id == was } ?? rest.first { t in groups.values.contains { $0.selectedTab == t } }
                ?? rest[0]
            cells.append(cell(rest, showing: shown))
        }
        let rows = (cells.count + 2) / 3
        var next = 0
        let lines: [LayoutNode] = (0..<rows).map { rowIndex in
            let size = cells.count / rows + (rowIndex < cells.count % rows ? 1 : 0)
            defer { next += size }
            let row = cells[next..<next + size].map { LayoutNode.pane($0.id) }
            return row.count == 1 ? row[0] : .split(vertical: true, children: row)
        }
        groups = Dictionary(uniqueKeysWithValues: cells.map { ($0.id, $0) })
        root = lines.count == 1 ? lines[0] : .split(vertical: false, children: lines)
        focused = was.flatMap(group(of:)) ?? cells[0].id
    }

    /// The tabs with a pane to themselves, where there is room for every pane.
    public var alone: [TabRef] { (folded?.groups ?? groups).values.filter { $0.tabs.count == 1 }.flatMap(\.tabs) }

    /// The panes of a layout, to come back to.
    public struct Panes: Codable, Equatable {
        var root: LayoutNode?
        var groups: [String: GroupModel]
        var sizes: [String: [Double]]?
    }

    /// Puts every tab in one pane, where there's no room for more. `unfold` brings back the panes of `all`, the same
    /// layout as it is where there is.
    public mutating func fold(from all: WorkspaceLayout) {
        tile([])
        let isOne = (all.root?.sessions.count ?? 0) < 2
        folded = isOne ? nil : Panes(root: all.root, groups: all.groups, sizes: all.sizes)
    }

    /// Brings the panes back with the tabs they had in front, as wide as they were. The focused tab keeps the focus,
    /// and a tab that came since stands beside it.
    public mutating func unfold() {
        guard let panes = folded else { return }
        let now = paneTabs, front = focusedGroup?.selectedTab?.id
        (root, groups, sizes, folded) = (panes.root, panes.groups, panes.sizes, nil)
        let before = Set(paneTabs.map(\.id))
        for tab in paneTabs where !now.contains(where: { $0.id == tab.id }) { remove(tab.id) }
        groups = groups.mapValues { group in   // a page has gone on to another address
            var group = group
            group.tabs = group.tabs.compactMap { old in now.first { $0.id == old.id } }
            return group
        }
        if let front { bringForward(front) }
        for tab in now where !before.contains(tab.id) { take(tab) }
        if let front { bringForward(front) }
    }
}
