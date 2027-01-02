// A new tree put in the place of the one shown, row by row.
import AppKit
@_spi(Window) import KelpKit

extension SidebarController {
    /// Puts the tree `next` in the place of the one shown. A row that stays under its parent keeps its node, and so its
    /// view: made anew, all of them held the window up for nearly half a second at each chat that came or went.
    func merge(_ next: [Node]) {
        var changes: [(parent: Node?, old: [Node], now: [Node])] = []
        func taken(_ next: [Node], over old: [Node], under parent: Node?) -> [Node] {
            var left = Dictionary(old.map { ($0.key, $0) }) { first, _ in first }
            let now = next.map { fresh in
                guard let kept = left[fresh.key], kept.under == fresh.under else { return fresh }   // else further in
                left[fresh.key] = nil
                return kept
            }
            changes.append((parent, old, now))
            for (kept, fresh) in zip(now, next) where kept !== fresh {
                (kept.workspace, kept.branch) = (fresh.workspace, fresh.branch)
                (kept.hidden, kept.older) = (fresh.hidden, fresh.older)
                kept.children = taken(fresh.children, over: kept.children, under: kept)
            }
            return now
        }
        roots = taken(next, over: roots, under: nil)
        for (parent, old, now) in changes {
            let moves = now.difference(from: old)
            for case .remove(let at, _, _) in moves.removals.reversed() {
                outline.removeItems(at: [at], inParent: parent)
            }
            for case .insert(let at, _, _) in moves.insertions { outline.insertItems(at: [at], inParent: parent) }
            // Whether it opens at all, and the number in the parked ones' heading.
            if let parent, old.isEmpty != now.isEmpty || parent.kind == .parked { outline.reloadItem(parent) }
        }
    }

    /// Opens the rows that aren't folded, with the rows in them, and closes the ones that are. A project is never
    /// folded in the outline: its fold is in the tree, which then lists only its screens. Open files and pages start
    /// folded.
    func openRows() {
        let folded = collapsed, opened = filesOpen
        func show(_ rows: [Node]) {
            for row in rows where !row.children.isEmpty {
                if row.foldsTabs ? opened.contains(row.key) : Self.isHeader(row) || !folded.contains(row.key) {
                    outline.expandItem(row)
                    show(row.children)
                } else if outline.isItemExpanded(row) {
                    outline.collapseItem(row)
                }
            }
        }
        show(roots)
    }
}
