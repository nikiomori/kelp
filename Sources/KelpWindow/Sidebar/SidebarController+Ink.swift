// The sidebar's controller in the ink: the colours and font it follows, the chats the other panes show, and the
// hairlines down open parents.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

extension SidebarController {
    /// Follows the theme's ink and the window's look: the frame (Chats has none) takes the look, and a new ink
    /// makes the cells again.
    func followInk(_ card: SidebarCard? = nil) {
        track(owner: self) { [app] in
            Values(SidebarInk.of(app), app.themes.look)
        } changed: { [weak self, app] _ in
            guard let self else { return }
            let ink = SidebarInk.of(app)
            card?.look = app.themes.look
            guard ink != self.ink else { return }
            let first = self.ink == nil
            self.ink = ink
            if first { return }
            shape = []   // the cells set their fonts and colours when they are made
            refresh()
        }
    }

    /// The chats on screen in the other panes get a dotted line under their names, and so does a page of a chat that
    /// shows in the pages' half. Limit: a zoomed pane hides the others, and they keep their lines.
    func followPanes() {
        let shown = { [app] () -> Set<String> in
            let beside = app.workbench.workspaceId.map { app.workbench.layouts[$0].shownBeside.map(\.uri) } ?? []
            let page = [app.workbench.chatPage?.tab].compactMap { $0 }
            return Set(beside.filter { TabURI.scheme($0) == "session" }.map(TabURI.body) + page)
        }
        track(owner: self) { [app] in
            // A page that has the keys takes the solid line along. AppKit follows what a row reads as it lays itself
            // out by itself, but only since macOS 26.
            Values(shown(), app.workbench.webHasKeys, app.workbench.sight)
        } changed: { [weak self] _ in
            guard let self else { return }
            let ids = shown()
            onScreen = ids
            for row in 0..<outline.numberOfRows {
                guard let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell else {
                    continue
                }
                switch cell.node.kind {
                case .agent(let id), .page(_, let id): cell.onScreen = ids.contains(id)
                default: break
                }
                cell.showUnderline()
            }
        }
    }

    /// While the pointer rests on a chat, its row, files and pages keep their ink and the rest go grey
    /// (`SidebarCell.showLight`).
    func followLight() {
        track(owner: self, now: false) { [app] in
            app.workbench.pointed
        } changed: { [weak self] _ in
            self?.outline.enumerateAvailableRowViews { view, _ in
                for case let cell as SidebarCell in view.subviews { cell.showLight() }
            }
        }
    }

    /// The row a guide from `row` runs down to: an open parent's last row.
    private func guideEnd(_ node: Node, _ row: Int) -> Int? {
        guard outline.isItemExpanded(node) else { return nil }
        var last = node
        while outline.isItemExpanded(last), let child = last.children.last { last = child }
        return outline.row(forItem: last)
    }

    /// Draws a hairline down from each open parent's icon to its last row, in the ink's
    /// guide shade. It moves with the rows, so it closes up with a fold.
    func placeGuides() {
        var shown: Set<String> = []
        let color = (ink ?? .of(app))(.guide).cgColor
        for row in 0..<outline.numberOfRows {
            guard let node = outline.item(atRow: row) as? Node, let end = guideEnd(node, row), end > row,
                let last = outline.item(atRow: end) as? Node
            else { continue }
            let x = outline.frameOfCell(atColumn: 0, row: row).minX + SidebarCell.lead + Metrics.iconSlot / 2
            let top = outline.rect(ofRow: row).maxY
            let bottom = outline.rect(ofRow: end).maxY - pads(last).bottom - Metrics.gapTight
            let frame = NSRect(x: floor(x), y: top, width: 1, height: max(0, bottom - top))
            shown.insert(node.key)
            if let guide = guides[node.key] {
                if guide.frame != frame { guide.animator().frame = frame }
                guide.layer?.backgroundColor = color
                continue
            }
            let guide = NSView(frame: frame)
            guide.wantsLayer = true
            guide.layer?.backgroundColor = color
            outline.addSubview(guide, positioned: .below, relativeTo: nil)
            guides[node.key] = guide
        }
        for (key, guide) in guides where !shown.contains(key) {
            guide.removeFromSuperview()
            guides[key] = nil
        }
    }
}
