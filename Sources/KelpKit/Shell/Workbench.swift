import AppKit
import Core
import DesignKit
import Observation
import WorkbenchKit

/// What's on screen: the selected workspace and what has focus in it. The app has one (`app.workbench`), and whatever
/// acts on the window (opening tabs, showing workspaces, focusing agents) goes through it.
@MainActor
@Observable
package final class Workbench {
    @ObservationIgnored @_spi(Window) public let app: AppModel
    /// The main window, once it's made (it hands itself over). Only Workbench*.swift reaches it, and the rest of the
    /// shell goes through the ways below (ArchitectureTests).
    @ObservationIgnored @_spi(Window) public weak var window: (any ShellWindow)?
    /// Brings the sidebar in sight for a name to be typed in it.
    @_spi(Window) public func bringList() { window?.bringList() }
    /// The card that says in full what a row or a tab holds (`ShellWindow.card`).
    func card(underTabs: Bool = false) -> (any RowCard)? { window?.card(underTabs: underTabs) }
    /// The main window's editor areas, one per recent workspace.
    @_spi(Window) public var editors: EditorHost? { window?.editors }
    /// The main window itself, which sheets, menus and the agents' cards hang off.
    package var mainWindow: NSWindow? { window?.window }
    /// Focus Mode puts the side panels away, and also what a tab adds over its content (breadcrumbs).
    package var inFocusMode = false
    /// What is in sight of the window's two halves, and whether the page's has the keys while both are.
    package internal(set) var sight = Sight.chats
    package var webHasKeys = false {
        didSet {
            if webHasKeys, chatPage == nil { following.isOn = false }   // the user is at a tab of their own
            guard webHasKeys != oldValue else { return }
            // The chats were used until now. Back at them it's noted a turn later: the user may be on their way to
            // another screen.
            if webHasKeys { return noteUsed() }
            DispatchQueue.main.async { [weak self] in if self?.webHasKeys == false { self?.noteUsed() } }
        }
    }
    /// When each screen was used last since Kelp started, for ⌃Tab: it came on screen, or the keys came or went.
    @ObservationIgnored private(set) var used: [String: Date] = [:]
    private func noteUsed() { if let id = page ?? workspaceId { used[id] = .now } }
    /// The chat's page that shows in the pages' half in place of the user's own tab (ChatPages.swift).
    package var chatPage: ChatPage?
    @ObservationIgnored @_spi(Window) public var following = PageFollowing()
    /// What brings the pages, once made (`makePlace`).
    package var place: WindowPlace?
    /// The empty groups whose time ran out and that are closing (`WorkspaceActions.closeIdle`). Their rows show the
    /// sand running out before they go.
    package var timeUp: Set<String> = []
    /// The sessions whose tabs are closing together (`EditorArea.closeTogether`): one banner speaks for them all.
    package internal(set) var closingTogether: Set<String> = []

    // What an extension may ask of the window (it never gets the window itself).
    /// Brings the window of the workspace on screen to the front, as after a sheet or a settings change made elsewhere.
    package func bringToFront() {
        revealMain()
        activeWindow?.makeKeyAndOrderFront(nil)
    }
    /// The content view of that window, where a menu with no button to open under shows (near its top).
    package var windowContent: NSView? { activeWindow?.contentView }
    /// The window the workspace on screen is in: a group's own window, or else the main window. Sheets hang off it.
    var activeWindow: NSWindow? { window?.editors.ownWindow(workspaceId) ?? window?.window }
    /// Shows an inspector panel by its id ("files", "ci"…).
    package func showPanel(_ id: String) { window?.showInspector(panel: id, keys: false) }
    /// The panel's controller once the inspector has built it. It is nil before the panel is first shown.
    package func builtPanel(_ id: String) -> NSViewController? { window?.builtPanel(id) }
    /// Shows the panel `id` with `path` lit among its rows (`RevealsPath`): a folder an agent named, in Files. The
    /// inspector builds the panel on the next run-loop turn.
    package func reveal(_ path: String, inPanel id: String) {
        showPanel(id)
        DispatchQueue.main.async { [self] in (builtPanel(id) as? RevealsPath)?.reveal(path) }
    }
    /// Whether a second click on its icon closed the panel, which leaves the column of icons (`iconsAlone`).
    package var panelClosed = UserDefaults.standard.bool(forKey: "inspector.panelClosed") {
        didSet { UserDefaults.standard.set(panelClosed, forKey: "inspector.panelClosed") }
    }
    /// The panel the chats had when a page took the window, with "closed" after it when it was (`changePanel`), and
    /// whether the user closed the pages' tabs there.
    var panelOfChats = UserDefaults.standard.stringArray(forKey: "inspector.ofChats") {
        didSet { UserDefaults.standard.set(panelOfChats, forKey: "inspector.ofChats") }
    }
    var tabsClosed = UserDefaults.standard.bool(forKey: "inspector.tabsClosed") {
        didSet { UserDefaults.standard.set(tabsClosed, forKey: "inspector.tabsClosed") }
    }
    /// Whether the icons have a column of their own to stay in: not in a row over or under the panel, nor in an
    /// inspector put away at the window's edge, which comes in whole.
    @_spi(Window) public var hasIconColumn: Bool {
        let settings = app.settings
        return settings[SettingKeys.inspectorIconsPosition] == "side" && !settings[SettingKeys.inspectorAutoHide]
            && !inFocusMode
    }
    @_spi(Window) public var iconsAlone: Bool { (panelClosed || panelGivesWay) && hasIconColumn }
    /// Whether the panel has its icons alone, or nothing, because the pages need its room (the window's rules say).
    package var panelGivesWay = false
    /// The user opens the panel, or closes it by a second click on its icon. One over the page only goes.
    @_spi(Window) public func setPanel(open: Bool) {
        if !open, window?.putPanelAway() == true { return }
        panelClosed = !open
        if sight == .web, !hasOtherPanel { tabsClosed = !open }
        if open { window?.panelChosen() } else { window?.followWall() }
    }
    /// True when the inspector is in its column beside the editors, not hidden or only peeking over them (the window
    /// sets this).
    package var inspectorDocked = false
    /// The workspace the main window shows. `workspaceId` differs while a group's own window has the keys.
    package var mainWorkspaceId: String?
    package var workspaceId: String? {
        didSet {
            app.uiState["workbench.lastWorkspace"] = workspaceId.map(JSONValue.string)
        }
    }
    /// Moves what is on screen now to the front of ⌃Tab's order: the server's page if one is shown over a workspace,
    /// or else the workspace.
    func noteShown() {
        guard let id = page ?? workspaceId else { return }
        if !webHasKeys { noteUsed() }
        app.uiState["workbench.recentWorkspaces"] = .array(
            ([id] + recentWorkspaces.filter { $0 != id }).prefix(50).map(JSONValue.string))
        if let project = app.worktree(id)?.repoId { ProjectsOpened(app).note(project) }
    }
    /// A page that is a place of its own, such as a server's page ("host:<name>"). It fills the editor area, with no
    /// tabs, until a workspace is shown again. `workspaceId` stays the workspace the page was shown over.
    package internal(set) var page: String?
    /// The screens of their own that are open (`TabProvider.ownScreen`), on screen or behind a workspace. Each has a
    /// row over the projects until it's closed (`close(screen:)`).
    package var screens: [String] = []
    /// The chat with Agents Overview's agent while it is asked for on the page (nil while closed), which shows it
    /// (`OverviewTab`).
    package var chatOnPage: String?
    /// Workspaces, server pages and `screens` by when they were last on screen, latest first, kept across launches.
    /// This is ⌃Tab's order.
    var recentWorkspaces: [String] { app.uiState.strings("workbench.recentWorkspaces") }
    init(app: AppModel) {
        self.app = app
        // What was looked at last follows the focus as it moves, and as another workspace comes on screen.
        track(owner: self, now: false) { [weak self] in
            [self?.workspaceId, self?.focusedTab, self?.mainWorkspaceId]
        } changed: { [weak self] _ in
            self?.focusMoved()
        }
    }
    /// The URI of the tab with focus in the workspace on screen, from its layout. The sidebar marks the row of that
    /// tab's agent. nil while only a page is in sight.
    package var focusedTab: String? {
        chatsInSight ? workspaceId.flatMap { layouts[$0].focusedGroup?.selectedTab?.uri } : nil
    }
    /// The id of that tab: two pages can show one address.
    @_spi(Window) public var focusedTabId: String? { workspaceId.flatMap { layouts[$0].focusedGroup?.selectedTab?.id } }
    /// What the web pages' tabs show, by tab id, for their rows in the sidebar. An editor area writes it as it makes a
    /// page and as the page changes. A page let go of keeps its name here until its tab closes.
    package var pageLooks: [String: TabLook] = [:]
    /// What is dragged now that only a chat takes (ChatGift.swift), and its drag, which AppKit doesn't keep.
    package internal(set) var gift: ChatGift?
    @ObservationIgnored var giftDrag: GiftDrag?
    @ObservationIgnored var copiedChat: CopiedChat?   // what Copy Link copied (ChatLinks.swift)
    /// What builds each sleeping page again, by tab id (`SleepingTab`).
    @ObservationIgnored var asleep: [String: @MainActor () -> TabContent] = [:]
    /// Whether the workspace on screen puts its agents side by side as they open (the title bar's button, ⌃⌘T).
    var sideBySide: Bool { workspaceId.map { layouts[$0].manual != true && !hasOnePane($0) } ?? true }
    /// The session last looked at in the workspace on screen, or else its newest chat. "Send to agent" and the diff's
    /// review go to it. It stays while a file or a page has the focus.
    package var lastSession: String?
    /// The agent chat looked at last in the workspace on screen (the focused tab, when that is one), else the
    /// workspace's newest that hasn't exited. Skills & MCP, the Map and the Artifacts panel follow it.
    package var agentInFront: Session? { agent(in: workspaceId, last: lastSession) }
    /// The chat `last` when it is an agent's in that workspace, else the newest there.
    func agent(in workspace: String?, last: String?) -> Session? {
        if let last = last.flatMap(app.session), last.worktreeId == workspace, last.isAgent { return last }
        return app.sessions.last { $0.worktreeId == workspace && $0.isChat && $0.isAgent && $0.status != .exited }
    }
    /// The chat the pointer rests on: its tab, its row, or a tab it opened (`point(at:)`). Its tabs are lit in place of
    /// the chat in front's while the pointer stays.
    package var pointed: String?
    /// Waits for the pointer to rest before the light moves (`point(at:)`).
    @ObservationIgnored let pointing = Debounce()
    /// When the pointer last left a chat, so the next one lights sooner, as the next hover card opens.
    @ObservationIgnored var pointedLeft: Date?
    /// The agent the user last prompted, in any workspace: its turn began while its tab had the focus, or Send to
    /// Agent typed into it. ⇧⌘U goes back to it when no agent needs you.
    var lastPrompted: String?
    /// Answers a chat that asks instead of going to it (the Agents built-in's card). It is handed the chat and where
    /// the card stands, and says whether it took the chat.
    @ObservationIgnored package var answerHere: ((Session, AnswerPlace) -> Bool)?
    /// Puts what is dropped for a chat in its message without sending it (the Agents built-in's pane). False when it
    /// can't. `told` hears whether it is in, which a photo still on its way or a copy to a host is only later.
    @ObservationIgnored package var takeDrop:
        ((_ chat: String, NSPasteboard, _ told: @escaping @MainActor (Bool) -> Void) -> Bool)?
    /// Opens all that was said in a chat as a document beside it (the Agents built-in's).
    @ObservationIgnored package var openDocument: ((_ chat: String) -> Void)?
    /// The window before the user, or nil with another app in front: tests say.
    @ObservationIgnored var windowInFront: @MainActor () -> NSWindow? = { NSApp.isActive ? NSApp.mainWindow : nil }
    /// The chat whose question that card shows: no macOS notification repeats it meanwhile.
    @ObservationIgnored package var answering: String?
    /// The servers that don't answer, as the terminals trying to reach them say (the Agents built-in's `HostHeal`).
    package var unreachable: Set<String> = []
    package func isUnreachable(_ session: Session) -> Bool {
        !unreachable.isEmpty && AgentCatalog.host(app.worktree(session.worktreeId)).map(unreachable.contains) == true
    }
    /// The file last looked at there (an extension's `{file}`). It stays while a terminal has the focus.
    var focusedFile: String?

    private func focusMoved() {
        let uri = focusedTab ?? ""
        switch TabURI.scheme(uri) {
        case "session": lastSession = TabURI.body(uri)
        case "file": focusedFile = TabURI.filePath(uri).path
        default: break
        }
        if lastSession.flatMap({ app.session($0)?.worktreeId }) != workspaceId {
            lastSession = app.sessions.last { $0.worktreeId == workspaceId && $0.status != .exited && $0.isChat }?.id
        }
        followChat()
        app.publishUIState()
    }
    /// "": the first one.
    package var inspectorPanel: String = UserDefaults.standard.string(forKey: "inspectorPanel") ?? "" {
        didSet { UserDefaults.standard.set(inspectorPanel, forKey: "inspectorPanel") }
    }
    /// Files opened from Finder, each in a small window of its own (`openMini`), oldest first.
    @ObservationIgnored var miniWindows: [MiniKelpWindow] = []
    /// Shows the main window, while Kelp started for a file from Finder shows only its Mini window (`revealMain`).
    @ObservationIgnored @_spi(Window) public var mainWaits: (@MainActor () -> Void)?
    /// Server and machine pages in windows of their own, by URI (`openInOwnWindow`).
    @ObservationIgnored @_spi(Window) public var pageWindows: [String: OwnWindow] = [:]
    /// Every workspace's layout, loaded or not (`WorkspaceLayouts`).
    @ObservationIgnored @_spi(Window) public lazy var layouts = WorkspaceLayouts(state: app.uiState)
    /// What ⇧⌘T brings back. It lives here, not in `EditorArea`, because an area not seen lately leaves memory.
    var closedTabs = ClosedTabs()
    /// The groups closed in the last minute, latest last, which ⇧⌘T brings back too (`nextClosedGroup`).
    var closedGroups: [ClosedGroup] = []
    /// How long a closed group can come back, the minute Kelp holds a closed tab's session. Tests shorten it.
    @ObservationIgnored var groupUndoFor: TimeInterval = 60
    /// The history for Back / Forward (⌃⌘← / ⌃⌘→). It is observed, so the title bar's arrows follow it.
    var history = WorkspaceHistory()
    /// Columns × rows of the last terminal seen on screen, used to size the next terminal before it's shown. It is kept
    /// across launches, because the window usually opens at the same size.
    @ObservationIgnored package var terminalGrid: (cols: Int, rows: Int)? = {
        let grid = UserDefaults.standard.array(forKey: "terminal.lastGrid") as? [Int] ?? []
        return grid.count == 2 ? (grid[0], grid[1]) : nil
    }()
    {
        didSet {
            if let grid = terminalGrid, grid != oldValue ?? (0, 0) {
                UserDefaults.standard.set([grid.cols, grid.rows], forKey: "terminal.lastGrid")
            }
        }
    }
}

/// A panel that shows a path among its rows on request: Files, for `Workbench.reveal(_:inPanel:)`.
@MainActor
package protocol RevealsPath: AnyObject { func reveal(_ path: String) }
