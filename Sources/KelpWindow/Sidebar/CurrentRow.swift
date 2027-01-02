import AppKit
import DesignKit
@_spi(Window) import KelpKit

/// The row you're on (the group on screen, or the chat open in it), once it scrolled out of the list: a capsule at the
/// edge it went past (`EdgeLocator`) brings it back. A row hidden by a fold isn't scrolled out, so it brings nothing.
extension SidebarController {
    func placeLocator() {
        locator.place(over: scroll)
        locator.onClick = { [weak self] in self?.revealCurrent() }
        scroll.contentView.postsBoundsChangedNotifications = true
        outline.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(listScrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
        center.addObserver(
            self, selector: #selector(listMoved), name: NSView.frameDidChangeNotification, object: outline)
    }

    @objc private func listMoved() { locateCurrent() }
    @objc private func listScrolled() {
        locateCurrent()
        pointerScrolled()
    }

    /// A scroll under a still pointer brings another row under it without a mouse move: the card of the row that went
    /// is put away, and the glow goes to the project now under the pointer.
    func pointerScrolled() {
        card.scrolled()
        // As the pointer's moves, only in the key window: another window's list gets no exit to put the glow out.
        guard let window = view.window, window.isKeyWindow else { return }
        let point = outline.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let row = outline.visibleRect.contains(point) && renaming == nil ? outline.row(at: point) : -1
        let key = row >= 0 ? project(atRow: row) : nil
        if key != glowing { glowing = key != nil && windowUnderPointer() == window.windowNumber ? key : nil }
    }

    /// The row of what's on screen (`syncSelection` picks it), while one row is picked.
    var currentRow: Int? { outline.selectedRowIndexes.count == 1 ? outline.selectedRow : nil }

    /// Shows the capsule while the row you're on is wholly out of the list's view, and hides it once any of it shows.
    func locateCurrent() {
        guard let row = currentRow, let node = outline.item(atRow: row) as? Node, !underFold(node),
            let edge = EdgeLocator.edge(of: outline.rect(ofRow: row), in: scroll.documentVisibleRect, vertical: true)
        else { return locator.point(to: nil, image: nil, label: "") }
        locator.point(
            to: edge, image: icon(of: node), label: String(localized: "Show the current group: \(name(of: node))"))
    }

    /// Scrolls the row you're on to a third of the way down the list and lights it briefly (Reveal Current Group, and
    /// the capsule's click). The keyboard stays where it was.
    func revealCurrent() {
        guard let row = currentRow else {
            chats?.revealCurrent()   // the row you're on is in Chats' list
            return
        }
        let clip = scroll.contentView, height = clip.bounds.height
        let top = min(max(0, outline.rect(ofRow: row).midY - height / 3), max(0, outline.frame.height - height))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.appear)
            ctx.timingFunction = Motion.soft
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: top))
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {   // AppKit ends the group on the main thread
                guard let self, self.currentRow == row,
                    let view = self.outline.rowView(atRow: row, makeIfNecessary: false) as? SidebarRowView
                else { return }
                view.lightUp(view.pillRect, radius: SidebarRowView.pillRadius(inCard: view.cardInset != nil))
            }
        }
        scroll.reflectScrolledClipView(clip)
    }

    /// What the row shows first: the project's icon, the group's, or the chat's agent.
    private func icon(of node: Node) -> NSImage? {
        switch node.kind {
        case .project(let id): return app.repo(id).map { ProjectIcon.image(for: $0.path, app: app) }
        case .workspace(let id):
            guard let worktree = app.worktree(id) else { return nil }
            let own = (outline.parent(forItem: node) as? Node)?.workspace == id
            return SidebarCell.groupIcon(onBranch: worktree.path != app.repo(worktree.repoId)?.path, own: own)
        case .agent(let id): return app.session(id).flatMap { app.catalog.icon($0.agent, size: AgentFace.side) }
        case .file: return .symbol("doc")
        case .page(_, let tab): return app.workbench.pageLooks[tab]?.icon ?? .symbol("safari")
        case .screen(let uri): return app.extensions.ownScreen(uri)?.icon
        case .host, .parked, .files, .pages, .older: return nil
        }
    }

    private func name(of node: Node) -> String {
        switch node.kind {
        case .project(let id): app.projectName(id) ?? ""
        case .workspace(let id): app.worktree(id)?.displayName ?? ""
        case .agent(let id): app.session(id).map(app.catalog.displayName) ?? ""
        case .host(let host): host
        case .file(_, let uri): SidebarCell.fileName(uri)
        case .page(let id, let tab): SidebarCell.pageTitle(tab, on: id, app)
        case .screen(let uri): app.extensions.ownScreen(uri)?.title ?? ""
        case .parked, .files, .pages, .older: ""
        }
    }
}
