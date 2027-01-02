import AppKit
import Core
import CorePhone
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI
import WorkbenchKit

/// Projects → workspaces → agents in a source-list outline (like Finder and Xcode).
/// Status changes update the visible cells in place. The outline reloads only when the shape of the tree changes.
@MainActor
final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate,
    NSTextFieldDelegate
{
    let app: AppModel
    /// Whether this is Chats' list (`chats`): the chats outside every project, which every profile shares.
    let holdsChats: Bool
    init(app: AppModel, holdsChats: Bool = false) {
        (self.app, self.holdsChats) = (app, holdsChats)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    final class Node: NSObject {
        let kind: SidebarItem.Kind
        var children: [Node] = []
        /// The project's own screen, which the project's row stands for, or the group a chat is alone in, which the
        /// chat's row stands for (SidebarItem.workspace).
        var workspace: String?
        /// The chat that made this group, when the group sits under it (SidebarItem.under). The group's row and the
        /// rows of its chats then stand a step further in.
        var under: String?
        /// On a chat, its own branch's workspace, whose marks its row shows (SidebarItem.branch).
        var branch: String?
        /// On a row of a folded project, the chats the fold hides, shown as logos (SidebarItem.hidden).
        var hidden: [String] = []
        /// On the row of older projects, the projects it folds (`SidebarItem.older`).
        var older: [String] = []
        /// Whether anything is under the row: rows, or chats a fold holds as logos. A project that holds something is
        /// drawn on its card, folded or not.
        var holds: Bool { !children.isEmpty || !hidden.isEmpty }
        init(_ kind: SidebarItem.Kind) { self.kind = kind }
        var key: String {
            switch kind {
            case .project(let id): "p:" + id
            case .workspace(let id): "w:" + id
            case .agent(let id): "a:" + id
            case .host(let host): "h:" + host
            case .parked: "parked"
            case .older: "older"
            case .screen(let uri): "s:" + uri
            case .files(let id): "o:" + id
            case .file(let id, let uri): "f:" + id + "|" + uri
            case .pages(let id): "b:" + id
            case .page(let id, let tab): "t:" + id + "|" + tab
            }
        }
        /// The card a row shows. A project's row stands for its own screen while the project has no other; once it has
        /// several, its card is the project's, with every screen's chats. A group a chat made, under that chat, is no
        /// screen of the project's.
        var cardKind: SidebarItem.Kind {
            guard case .project = kind, let workspace else { return kind }
            let screens = children.contains {
                if case .workspace = $0.kind { $0.under == nil } else { $0.aloneIn != nil && $0.under == nil }
            }
            return screens ? kind : .workspace(workspace)
        }
        /// What a dragged row reorders: a project's id or a workspace's id.
        var id: String? {
            switch kind {
            case .project(let id), .workspace(let id): id
            case .agent: aloneIn
            default: nil
            }
        }
    }

    let outline = SidebarOutline()
    let scroll = SidebarScrollView()
    /// The card the list and the blocks under it sit on.
    private(set) weak var listCard: SidebarCard?
    /// The colours and font the rows are drawn in (`SidebarInk`). The cells are made again when it changes.
    var ink: SidebarInk?
    /// The capsule that brings back the row you're on once it scrolled out of the list (`locateCurrent`).
    let locator = EdgeLocator()
    /// Add Project's place from the right, which the gutter moves (`placeBar`).
    var addTrailing = NSLayoutConstraint()
    private var sectionsTrailing = NSLayoutConstraint()
    /// Who needs you and who's at work, which the window puts in the title bar over the list (`MainWindow`).
    private(set) lazy var summary = AgentSummary(app: app)
    /// The bar over the list: All, the projects' icons, ⋯N, +.
    private(set) lazy var projectsBar = ProjectsBar(owner: self)
    /// Watches the list's frame for changes (`keepOpenInView`). It is removed with the sidebar.
    var frameWatch: NSObjectProtocol?
    /// The timer that moves the times on the rows forward. It stops with the sidebar.
    private(set) var clock: Timer?
    isolated deinit {
        frameWatch.map(NotificationCenter.default.removeObserver)
        clock?.invalidate()
    }
    /// The stack where the built-ins' blocks go (`Contributions.sidebarSections`).
    weak var sections: NSStackView?
    /// Room on the right that belongs to the sidebar itself. It is the floating sidebar's 8 pt margin inside its
    /// border, or 0 when docked (the gap before the editor card then lies past the column's edge). The list's card and
    /// Add Project stop short of it.
    var gutter: CGFloat = 0 {
        didSet {
            guard gutter != oldValue else { return }
            addTrailing.constant = -Metrics.gap - gutter
            sectionsTrailing.constant = -gutter
        }
    }
    /// Rows that are on their way to being folded (SidebarFolding). The rows under them have no height and the card
    /// ends at them, while the outline still shows them. The number tells this fold apart from a later fold of the
    /// same row.
    var folding: [String: Int] = [:]
    var folds = 0
    /// Rows that just arrived. They have no height until they open out (`settle`).
    var arriving: Set<String> = []
    /// The chats being dragged to another group (`chatsLifted`).
    var chatDrag: ChatDrag?
    /// Each project's card, under its rows (`placeCards`).
    var cards: [String: ProjectCard] = [:]
    /// The chats on screen in the panes besides the focused one, whose names get a dotted line.
    var onScreen: Set<String> = []
    /// The hairline down each open parent's rows, by the parent's key (`placeGuides`).
    var guides: [String: NSView] = [:]
    /// The project whose group the pointer is over (`glow`).
    var glowing: String? {
        didSet {
            if glowing != oldValue {
                glow(oldValue, false)
                glow(glowing, true)
            }
        }
    }
    var roots: [Node] = [] { didSet { index = NodeIndex(roots) } }
    /// The rows by key and by the workspace they stand for, made again with the tree, so finding a session's rows
    /// doesn't walk the whole tree for each session that changed.
    private(set) var index = NodeIndex([])
    var shape: [String] = []
    /// Project id → the host the project is on. A host's header and its projects share one hatched card
    /// (`placeCards`).
    var projectHosts: [String: String] = [:]
    /// The projects with something in them at the last build, whether the list shows them or not (`ProjectsBar`).
    var busyProjects: Set<String> = []
    var collapsed: Set<String> {
        get { Set(app.uiState.strings("sidebar.collapsed")) }
        set { app.uiState["sidebar.collapsed"] = try? .from(newValue.sorted()) }
    }
    var syncing = false
    /// The workspace whose project syncSelection last opened (or found open).
    var revealed: String?
    /// The workspace or project (`project`) whose name is being edited in its row.
    var renaming: (id: String, project: Bool)?
    lazy var card = HoverCard(app: app)
    var rowHeights: [CGFloat] = []
    /// True until the rows that are to be updated are (`updateRowsSoon`).
    var updatesRows = false
    /// The row height for one pass over the rows (`updateCard`), so settings and UserDefaults are read once, not per
    /// row.
    var passRowBase: CGFloat?
    /// The sessions the rows last showed (`sessionsChanged`).
    var shownBefore: [Session] = []
    /// Where the rows of those sessions were (`place`). When that changes, the tree is built again.
    var shownPlaces: [String]?
    /// True while a server's header is folding or opening. Its projects then animate, however many there are
    /// (`fewRows`).
    var foldingHost = false
    /// The profiles' avatars at the foot of the list, and the profile it lists, for a switch to slide the way it goes.
    lazy var profileRow = ProfileRow(app: app)
    var listsProfile = Profile.defaultId
    /// Chats' own list, under the projects' and over the profiles' row, so it stays put when the projects slide to
    /// another profile; and its height, that of its rows (`loadChats`).
    var chats: SidebarController?
    var chatsFit: NSLayoutConstraint?

    override func loadView() {
        let col = NSTableColumn(identifier: .init("main"))
        col.resizingMask = .autoresizingMask
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.autoresizesOutlineColumn = false   // as wide as the sidebar, not as its longest open row
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .custom
        outline.selectionHighlightStyle = .none   // SidebarRowView draws the selection as a pill
        outline.floatsGroupRows = false
        outline.indentationPerLevel = Metrics.indentStep
        outline.onRight = { [weak self] row in
            guard let self, let node = outline.item(atRow: row) as? Node, Self.isHeader(node),
                collapsed.contains(node.key)
            else { return false }
            unfold(node)
            return true
        }
        outline.steps = { [weak self] row in
            guard let self, let node = outline.item(atRow: row) as? Node else { return 0 }
            return node.under ?? (outline.parent(forItem: node) as? Node)?.under == nil ? 0 : 1
        }
        outline.pads = { [weak self] in (self?.outline.item(atRow: $0) as? Node).flatMap { self?.pads($0) } ?? (0, 0) }
        outline.inCard = { [weak self] in
            (self?.outline.item(atRow: $0) as? Node).flatMap { self?.cardInset($0) } != nil
        }
        outline.rests = { [weak self] in (self?.outline.item(atRow: $0) as? Node).flatMap { self?.rest($0) } ?? 0 }
        outline.allowsMultipleSelection = true   // ⌘/⇧-click picks several rows, and the menu acts on all of them
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.doubleAction = #selector(doubleClicked)
        // A Finder folder becomes a project; rows reorder; a chat goes to another group; a page or a
        // part of one goes to a chat.
        outline.registerForDraggedTypes([.fileURL, Self.rowType, Self.chatType, .kelpTab, .chatGift])
        outline.dragLeft = { [weak self] in self?.lightGroups(over: nil) }
        followGift()
        outline.springs = { [weak self] in self?.agent(atRow: $0) != nil }   // a file held over an agent opens it
        outline.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self, userInfo: nil))
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        scroll.documentView = outline
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false   // starts under the line above projects, not the title bar
        if holdsChats { return loadChats() }
        // When the list gets shorter (the limits below load), the selected workspace stays in view.
        scroll.postsFrameChangedNotifications = true
        frameWatch = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: scroll, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOpenInView() }   // queue: .main
        }

        // The built-ins' own blocks (Machines, the plan limits at the foot) go under the projects. They are made again
        // when a built-in is turned on or off.
        let machines = SidebarFoot()
        sections = machines
        track(owner: self) { [app] in
            app.extensions.all.sidebarSections.map(\.id)
        } changed: { [weak self] _ in
            self?.makeSections()
        }
        let root = NSView()
        let card = SidebarCard()
        listCard = card
        followInk(card)
        let bar = projectsBar
        for part in [card, summary] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(part)
        }
        let chats = placeChats()
        for part in [bar, scroll, chats.view, machines] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(part)
        }
        summary.light = { [weak self] ids in self?.light(sessions: ids) }
        sectionsTrailing = card.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        placeBar(bar, in: root, card: card, scroll: scroll)
        NSLayoutConstraint.activate([
            // The list stands off the window's edge as the editor area's sheet does.
            card.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Card.gap), sectionsTrailing,
            card.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Card.gap),
            bar.topAnchor.constraint(equalTo: card.topAnchor),
            bar.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: chats.view.topAnchor),
            chats.view.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            chats.view.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            chats.view.bottomAnchor.constraint(equalTo: machines.topAnchor),
            chats.view.heightAnchor.constraint(lessThanOrEqualTo: card.heightAnchor, multiplier: 1 / 3),
            machines.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            machines.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            machines.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])
        view = root
        placeLocator()
        followModel()
    }

    /// Builds the tree again only when a row arrives, goes or moves. An agent's news (a few times a second while it
    /// works) only updates the rows that show it.
    private func followSessions() {
        track(owner: self) { [app] in
            app.workbench.shownSessions
        } changed: { [weak self] now in
            guard let self else { return }
            let places = now.map(Self.place)
            if places != shownPlaces {
                shownPlaces = places
                refresh()
            }
            sessionsChanged(now)
        }
    }

    /// Sets up what the rows follow: the model's projects, sessions and settings, and the clock that moves their times
    /// forward.
    func followModel() {
        // What the tree is built from. Server headers and cards come and go with the built-in that makes them.
        track(owner: self) { [app] in
            Values(
                app.repos, app.worktrees, app.missingFolders, app.arrangement.order, app.arrangement.parked,
                app.arrangement.parkedBack, app.extensions.all.servers != nil, app.settings[SettingKeys.sidebarOrder],
                app.settings[SettingKeys.sidebarProjects], app.settings[SettingKeys.projectsBar],
                Self.madeWithTabs(app), app.workbench.screenRows, app.arrangement.projectProfiles,
                app.arrangement.profiles.map(\.id))
        } changed: { [weak self] _ in
            self?.refresh()
        }
        followProfile()
        followFiles()
        followPages()
        // A cell sets most of its fonts when it is made, so a new Text size makes the cells again.
        track(owner: self, now: false) { [app] in
            app.themes.chromeText
        } changed: { [weak self] _ in
            self?.shape = []
            self?.refresh()
        }
        followSessions()
        track(owner: self) { [app] in
            app.workbench.workspaceId
        } changed: { [weak self] _ in
            if self?.app.settings[SettingKeys.sidebarProjects] == "recent" { self?.refresh() }   // it may be older
            self?.syncSelection()
            self?.updateCard()
        }
        track(owner: self) { [app] in
            Values(app.workbench.page, app.workbench.focusedTab, app.workbench.focusedTabId)
        } changed: { [weak self] _ in
            self?.syncSelection()
        }
        followPanes()
        followLight()
        track(owner: self) { [app] in
            Values(
                app.gitState.stats, app.gitFolders.sorted().map { app.gitState.branch($0) },
                app.settings[SettingKeys.gitBadges],
                [SettingKeys.rowHeight, SettingKeys.agentDetail].map { app.settings[$0] })
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
        track(owner: self) { [app] in
            app.extensions.all.ci.map { ci in app.gitFolders.sorted().map { ci.pr($0)?.tip } } ?? []
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
        // The rows show which machine an agent runs in, but not the machine's CPU and memory (new every 5 s while
        // one runs), so only the marks are followed. These are the marks built-ins put on agents' rows (the machine
        // an agent runs in, the page it drives), followed as they change. An ended chat has no row, and most are.
        track(owner: self) { [app] in
            app.sessions.filter { $0.status != .exited }.map { app.extensions.rowMarks(.agent($0.id)) }
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
        ChatSharing.of(app).follow()
        track(owner: self) { [app] in
            Values(
                app.latest(SharedChatsEvent.self)?.chats ?? [], OverviewNeed.all(app).map(\.id),
                app.sessions.filter { $0.status == .waiting }.map(app.asks))
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
        track(owner: self) { [app] in
            app.extensions.all.ci?.rows() ?? [:]
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
        followRowLooks()
        followGroupLines()
        // "now" becomes "1m": a local clock moves the times on the right forward, without asking the daemon.
        clock = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in   // main run loop
            MainActor.assumeIsolated {
                if self?.view.window?.occlusionState.contains(.visible) == true { self?.updateVisibleCells() }
                // An empty group's hourglass counts down here, so the row goes when it reaches nothing.
                if let app = self?.app { WorkspaceActions(app).closeIdle() }
            }
        }
        track(owner: self) { [app] in
            app.workbench.timeUp
        } changed: { [weak self] _ in
            self?.updateRowsSoon()
        }
    }

    /// The window under the pointer. Moves come to the key window even under a popover; the row under it stays dark.
    var windowUnderPointer: () -> Int = {
        NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
    }
    /// The row it was last asked for, when, and whether the pointer was on it and not on a window over it.
    var asked: (row: Int, at: TimeInterval, isFree: Bool) = (-1, 0, false)
}
