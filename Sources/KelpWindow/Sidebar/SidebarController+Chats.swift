// Chats: the chats outside every project, in a list of their own under the projects' list, over the profiles' row.
// The projects are a profile's and slide away with it; Chats is every profile's, so it stays where it is.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

extension SidebarController {
    /// Makes Chats' list and puts its view in this sidebar (the projects' list), under the projects.
    func placeChats() -> SidebarController {
        let list = SidebarController(app: app, holdsChats: true)
        addChild(list)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        chats = list
        return list
    }

    /// Chats' view: its rows under the line that sets them off from the projects, as tall as they are. The projects'
    /// list keeps it to a third of the sidebar, past which it scrolls.
    func loadChats() {
        outline.style = .fullWidth   // without the room a source list keeps over its first row
        outline.backgroundColor = .clear
        let shelf = SidebarFoot()
        shelf.lined = [scroll]
        shelf.edgeInsets.top = Metrics.hairline
        shelf.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: shelf.widthAnchor).isActive = true
        let fit = shelf.heightAnchor.constraint(equalToConstant: 0)
        fit.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 1)   // never grows the window
        fit.isActive = true
        chatsFit = fit
        outline.postsFrameChangedNotifications = true
        frameWatch = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: outline, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitChats() }   // queue: .main
        }
        view = shelf
        followInk()
        followModel()
        fitChats()
    }

    private func fitChats() {
        let rows = outline.numberOfRows > 0 ? outline.rect(ofRow: outline.numberOfRows - 1).maxY : 0
        chatsFit?.constant = rows + Metrics.hairline
    }

    /// The tree of Chats' list: No Project's row and the chats under it, from every profile. A parked chat stays
    /// under the projects' Parked heading.
    func buildChats() -> [Node] {
        guard let loose = app.repos.first(where: NoProject.holds) else { return [] }
        var tree = SidebarTree(
            projects: [loose], workspaces: app.workspaces(of: loose), sessions: app.workbench.shownSessions)
        tree.parked = app.arrangement.parkedIds
        tree.foldedProjects = Set(collapsed.filter { $0.hasPrefix("p:") }.map { String($0.dropFirst(2)) })
        tree.withTabs = Self.madeWithTabs(app)
        tree.openFiles = Self.openFiles(app)
        tree.openPages = Self.openPages(app)
        return tree.build().filter { if case .parked = $0.kind { false } else { true } }.map(Self.node)
    }
}
