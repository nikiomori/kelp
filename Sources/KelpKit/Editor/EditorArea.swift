import AppKit
import Core
import DesignKit
import WorkbenchKit

package enum SplitDirection: String { case right, down }

/// One workspace's editor area: groups of tabs in a split tree. The tabs are made by the providers that extensions
/// register.
@MainActor
final class EditorArea: NSViewController {
    let app: AppModel
    let workspaceId: String
    /// The workspace's layout, kept by `Workbench.layouts`. A change the area makes to it is drawn at once.
    var layout: WorkspaceLayout {
        get { app.workbench.layouts[workspaceId] }
        set {
            drawn = newValue
            app.workbench.layouts[workspaceId] = newValue
        }
    }
    /// The layout as this area last drew it. A layout that differs was changed elsewhere (a tab opened off screen).
    private var drawn: WorkspaceLayout
    var contents: [String: TabContent] = [:] {   // by tab id
        didSet { for id in oldValue.keys where contents[id] == nil { app.workbench.silence(page: id) } }
    }
    var recent: [String] = []   // tab ids by when last shown, newest last (EditorRelease)
    var hiddenAt: [String: Date] = [:]   // since when each built tab is off screen (EditorRelease)
    var groupViews: [String: GroupView] = [:]
    /// Groups whose tabs changed while the area was off screen (`refreshShown`).
    var unshown: Set<String> = []
    /// The card under an agent's tab, shared by all of this workspace's strips, so moving the pointer along the tabs
    /// goes from card to card.
    private lazy var tabCard = HoverCard(app: app, underTabs: true)
    private var renders = 0
    var start: StartView?
    private var responderObservation: NSKeyValueObservation?
    var reconciledOnce = false
    /// The sessions here that ran at the last `reconcile`, to tell one that ended since.
    var running: Set<String> = []
    /// Sessions whose tab was just closed: until their kill lands, a daemon update mustn't bring the tab back.
    var closed: Set<String> = []
    /// Tabs asking before they close: a second ⌘W meanwhile doesn't ask again.
    var closing: Set<String> = []
    /// What's typed in the empty workspace's field.
    var startDraft = ""
    /// The group shown alone (⇧⌘↩), not saved: a relaunch shows every pane.
    var zoomed: String?
    /// Your tab while something opens aside: it stays in sight in a zoomed pane, or the one beside a web page.
    var staying: String?
    /// The page looked at on a card over the area (`Workbench.look`).
    var look: PageLook?
    /// The tabs of the chat in the light (`followLight`), for strips made after it changed.
    var litTabs: Set<String> = []
    /// The chats whose page asks the user in front of a pane here (`pagesAsking`), as the panes were last drawn.
    var asking: Set<String> = []

    var worktree: Worktree? { app.worktree(workspaceId) }

    init(app: AppModel, workspaceId: String) {
        self.app = app
        self.workspaceId = workspaceId
        drawn = app.workbench.layouts[workspaceId]
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let app = self.app
        let area = AreaView()
        area.cameBack = { [weak self] in self?.refreshUnshown() }
        area.left = { [weak self] in self?.endLook() }
        view = area
        // A tab opened, replaced or closed in this workspace while another workspace is on screen lands in the layout,
        // and is drawn here.
        track(owner: self, now: false) { [weak self] in
            self.map { $0.app.workbench.layouts[$0.workspaceId] }
        } changed: { [weak self] layout in
            if let layout { self?.changedElsewhere(layout) }
        }
        track(owner: self) { [app] in
            app.extensions.revision
        } changed: { [weak self] _ in
            self?.extensionsChanged()
        }
        track(owner: self) {
            app.fileIcons.revision
        } changed: { [weak self] _ in
            self?.groupViews.keys.forEach { self?.refreshGroup($0) }
        }
        // A run's tab follows the Run menu: it shows its port once it prints one, and its look once its files are read.
        // Any session's tab follows the ports it listens on, and a terminal the folders that tell it from another.
        track(owner: self) { [weak self, app] in
            (app.extensions.all.runs?.tabsFollow() ?? [])
                + (app.latest(PortsEvent.self, self?.workspaceId ?? "")?.ports ?? []).map { "\($0.port) \($0.session)" }
                + (self?.terminalFolders ?? [:]).map { "\($0.key) \($0.value)" }.sorted()
        } changed: { [weak self] _ in
            self?.groupViews.keys.forEach { self?.refreshGroup($0) }
        }
        // A muted agent's tab shows the bell its row does (`runLook`), and no pane has the keys while a page has them.
        // The tab of a page that shows in the pages' half says so.
        track(owner: self, now: false) {
            Values(app.arrangement.mutes, app.workbench.webHasKeys, app.workbench.chatPage)
        } changed: { [weak self] _ in
            self?.groupViews.keys.forEach { self?.refreshGroup($0) }
        }
        followLight()
        // A tab an agent drives (a page) shows who has it and lights while the agent acts there (`drivenLook`).
        track(owner: self, now: false) { [weak self, app] in
            app.extensions.all.tabs.compactMap(\.driven).flatMap { driven in
                driven(self?.workspaceId ?? "").map {
                    "\($0.key) \($0.value.session) \(String(describing: $0.value.hold)) \($0.value.login)"
                }
            }.sorted()
        } changed: { [weak self] _ in
            self?.groupViews.keys.forEach { self?.refreshGroup($0) }
        }
        // So does what says an agent works with a database: the mark on its tab, the glow of the database's.
        track(owner: self, now: false) { [weak self] in
            self?.workLooks ?? []
        } changed: { [weak self] _ in
            self?.groupViews.keys.forEach { self?.refreshGroup($0) }
        }
        track(owner: self) {
            app.themes.chromeText
        } changed: { [weak self] _ in   // the tabs' titles take the new size
            self?.groupViews.values.flatMap(\.strips).forEach { $0.restyle() }
        }
        track(owner: self, now: false) {
            app.settings[SettingKeys.tabWidth]
        } changed: { [weak self] width in
            self?.groupViews.values.flatMap(\.strips).forEach { $0.tabWidth = width }
        }
        track(owner: self, now: false) {
            app.settings[SettingKeys.tabHeight] == "compact"
        } changed: { [weak self] low in
            self?.groupViews.values.forEach { $0.strip.low = low }
        }
        // The empty workspace lists the agents that work here, with their icons; rebuild it when either changes. A
        // remote project's agents come from its host, which answers after the page first shows.
        track(owner: self) {
            app.availability.ids
        } changed: { [weak self] _ in
            self?.rebuildStart()
        }
        track(owner: self, now: false) {
            app.availability.onHost
        } changed: { [weak self] _ in
            self?.rebuildStart()
        }
        track(owner: self) {
            app.agentIcons.images.count
        } changed: { [weak self] _ in
            self?.rebuildStart()
            for gid in self?.layout.root?.sessions ?? [] { self?.refreshGroup(gid) }   // agent tabs get the real icon
        }
        // The default agent's button beside each "+".
        track(owner: self) { [weak self] in
            app.catalog.startable.map { _ in app.catalog.defaultAgent(in: self?.worktree) }
        } changed: { [weak self] _ in
            for gid in self?.layout.root?.sessions ?? [] { self?.refreshGroup(gid) }
        }
    }

    /// Turning an extension off takes its open tabs' content with it (they say how to turn it back on); turning it on
    /// brings the content back.
    private func extensionsChanged() {
        // A reloaded extension may have changed its view, so its tabs are built again from the new definition.
        let stale = contents.filter {
            TabURI.scheme($0.value.uri) == "ext"
                || (app.extensions.tabProvider(for: $0.value.uri) != nil) == ($0.value is UnavailableTab)
        }.map(\.key)
        guard !stale.isEmpty else { return }
        stale.forEach { contents[$0] = nil }
        render()
    }

    /// Handles a layout change made elsewhere (through `EditorHost`, for a workspace not on screen). A tab whose URI
    /// changed shows the new URI, and the panes follow.
    private func changedElsewhere(_ now: WorkspaceLayout) {
        guard now != drawn else { return }
        let before = Dictionary(drawn.allTabs.map { ($0.id, $0.uri) }) { first, _ in first }
        drawn = now
        for tab in now.allTabs where before[tab.id].map({ $0 != tab.uri }) == true {
            contents[tab.id] = nil
            app.workbench.asleep[tab.id] = nil
        }
        arrange()
        render()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        responderObservation = view.window?.observe(\.firstResponder, options: [.new]) { [weak self] w, _ in
            MainActor.assumeIsolated { self?.responderChanged(w.firstResponder) }   // the first responder changes on main
        }
    }
    override func viewWillDisappear() {
        super.viewWillDisappear()
        responderObservation = nil
    }

    // MARK: rendering

    /// The panes on show, kept to tell a change of shape from a tab moving.
    private var shownPanes: Set<String>?
    /// The pane tree on show (`render`).
    private var shownRoot: LayoutNode?
    /// The one to show: every pane, or the zoomed one.
    private var shape: LayoutNode? { zoomed.map { .pane($0) } ?? layout.root }
    /// Draws the panes anew when the zoom has gone to another, or is over.
    func redraw() { if let shownRoot, shownRoot != shape { render() } }
    /// Makes one of the panes as a web page comes beside them, and brings them back once it's gone.
    func reshape() { if let shownRoot, arrange() || shownRoot != shape { render() } }
    func render() {
        if let pane = zoomed {
            if layout.groups[pane] == nil || layout.root?.sessions.count == 1 {
                zoomed = nil
            } else if staying == nil, layout.focused != pane {
                layout.focused = pane   // a tab closed in it: nothing else is in sight to type in
            }
        }
        // A pane opened or closed: everything in the area changes place at once, so it fades into its new shape. A
        // zoomed pane moves instead (`ZoomMove`).
        let panes = hidesPanes ? nil : Set(layout.paneTabs.isEmpty ? [] : layout.root?.sessions ?? [])
        if let shownPanes, let panes, shownPanes != panes, view.window != nil { view.crossfade(Motion.base) }
        shownPanes = panes
        guard let root = shape, !layout.paneTabs.isEmpty else {
            for left in view.subviews where left !== start { left.removeFromSuperview() }
            shownRoot = nil
            showStart()
            return
        }
        if !hidesPanes, let sizes = layout.sizes { layout.sizes = sizes.filter { root.splitKeys.contains($0.key) } }
        // The same panes are refreshed where they stand. Building them again moved every pane into new split views,
        // and AppKit keeps what each view worked out from its old parents: each tab opened or closed left entries.
        // They are never out of the window on their way: whoever types in one keeps the keys, and a word half typed.
        let isNew = root != shownRoot || start != nil, old = isNew ? view.subviews : []
        if isNew {
            // A pane that moves deeper would keep the ones it was pinned with.
            NSLayoutConstraint.deactivate(view.constraints.filter { $0.secondItem === view })
            build(root) { view.pin($0) }
            shownRoot = root
        }
        start = nil
        // Build the focused group now and the others one per run-loop turn, because restoring a browser, files and
        // terminals together would otherwise hold the main thread for 100–200 ms. A newer render takes over the rest.
        renders += 1
        let gen = renders, first = layout.focusedGroup?.id ?? root.sessions.first
        if let first { refreshGroup(first) }   // it takes its tab along from a pane that goes now
        for left in old where left.superview === view { left.removeFromSuperview() }
        var rest = root.sessions.filter { $0 != first }
        func next() {
            guard !rest.isEmpty else { return }
            let gid = rest.removeFirst()
            DispatchQueue.main.async { [weak self] in
                guard let self, renders == gen else { return }
                refreshGroup(gid)
                next()
            }
        }
        next()
        for gid in groupViews.keys where layout.groups[gid] == nil { groupViews[gid] = nil }
        let live = Set(layout.allTabs.map(\.id))
        for id in contents.keys where !live.contains(id) { contents[id] = nil }
    }

    /// Builds the panes from the outside in: `put` places each view, and what is in it follows.
    private func build(_ node: LayoutNode, put: (NSView) -> Void) {
        switch node {
        case .pane(let gid): put(groupView(gid))
        case .split(let vertical, let kids):
            let sv = EqualizingSplitView()
            sv.isVertical = vertical
            sv.dividerStyle = .thin
            let key = LayoutNode.splitKey(kids)
            sv.identifier = NSUserInterfaceItemIdentifier(key)
            let saved = layout.sizes?[key].flatMap { $0.count == kids.count ? $0 : nil }
            let shares = saved ?? Array(repeating: 1 / Double(kids.count), count: kids.count)
            sv.frame.size = view.bounds.width > 0 ? view.bounds.size : NSSize(width: 1000, height: 700)
            put(sv)
            let size = sv.frame.size
            for (kid, share) in zip(kids, shares) {   // starting frames; NSSplitView keeps proportions from there
                build(kid) { child in
                    child.translatesAutoresizingMaskIntoConstraints = true
                    child.frame.size =
                        vertical
                        ? NSSize(width: size.width * share, height: size.height)
                        : NSSize(width: size.width, height: size.height * share)
                    sv.addArrangedSubview(child)
                }
            }
            sv.delegate = self   // it reports how all of them share the room, so not before they are in
        }
    }

    /// Where a tab dropped at the editor area's outer edge will go: half of the whole area along that side.
    private let outerHint = DropHint()
    private func showOuterHint(_ edge: NSRectEdge?) {
        guard let edge else { return outerHint.hide() }
        if outerHint.superview !== view { view.addSubview(outerHint, positioned: .above, relativeTo: nil) }
        let frame = view.bounds.insetBy(dx: 6, dy: 6)
        // The new pane's share once added: one more beside the panes already split along that side.
        let vertical = edge == .minX || edge == .maxX
        let count: CGFloat = {
            if case .split(let isVertical, let kids)? = layout.root, isVertical == vertical {
                CGFloat(kids.count + 1)
            } else {
                2
            }
        }()
        outerHint.show(frame.share(1 / count, from: edge))
    }

    /// View › Equalize Panes: every split back to equal shares.
    func equalizePanes() {
        guard layout.sizes != nil else { return }
        layout.sizes = nil
        render()
        focusSelected()
    }

    private func groupView(_ gid: String) -> GroupView {
        if let group = groupViews[gid] { return group }
        let group = GroupView(groupId: gid, themes: app.themes)
        for strip in group.strips {
            strip.onSelect = { [weak self] id in self?.select(id) }
            strip.onPoint = { [weak self] id in self?.pointed(tab: id) }
            strip.onClose = { [weak self] id in self?.closeTab(id) }
            strip.onCloseOthers = { [weak self] id in if let self { closeTabs(tabs(beside: id)) } }
            strip.onSound = { [weak self] id in self?.toggleSound(id) }
            strip.onMenu = { [weak self] id in self?.tabMenu(id) }
            strip.hint = { [app] in app.extensions.hint($0, $1) }
            strip.hoverCard = tabCard
            strip.tabWidth = app.settings[SettingKeys.tabWidth]
        }
        group.strip.addMenu = { [weak self] in self?.newTabMenu(group: gid) ?? NSMenu() }
        group.strip.onNewAgent = { [weak self] in
            self?.layout.focus(pane: gid)
            self?.startAgent()
        }
        group.strip.onZoom = { [weak self] in self?.toggleZoom(gid) }
        group.strip.low = app.settings[SettingKeys.tabHeight] == "compact"
        group.strip.onDropTab = { [weak self] id, index in
            guard let self, let group = layout.groups[gid] else { return }
            // The pages listed under the tabs have no place among them, nor count there.
            let (strip, pages) = rows(of: group)
            if pages.contains(where: { $0.id == id }) { return }
            if layout.group(of: id) != gid { arrangedByHand() }   // into another pane's strip, not reordering its own
            layout.move(id, to: gid, index: index < strip.count ? group.tabs.firstIndex(of: strip[index]) : nil)
            render()
        }
        group.editorFrame = { [weak self] in self.map { $0.view.convert($0.view.bounds, to: nil) } }
        group.showOuterHint = { [weak self] edge in self?.showOuterHint(edge) }
        group.onDropOuter = { [weak self] id, edge in
            guard let self else { return }
            arrangedByHand()
            layout.splitRoot(id, vertical: edge == .minX || edge == .maxX, before: edge == .minX || edge == .maxY)
            render()
            focusSelected()
        }
        group.onDropTab = { [weak self] id, edge in
            guard let self else { return }
            if edge != nil || layout.group(of: id) != gid { arrangedByHand() }
            switch edge {
            case nil: layout.move(id, to: gid)
            case .minX?: layout.split(id, from: gid, vertical: true, before: true)
            case .maxX?: layout.split(id, from: gid, vertical: true, before: false)
            case .maxY?: layout.split(id, from: gid, vertical: false, before: true)
            default: layout.split(id, from: gid, vertical: false, before: false)
            }
            render()
            focusSelected()
        }
        group.giftTab = { [weak self] in self?.gift(on: $0, toChatOf: gid) }
        group.strip.springs = { [weak self] id, drag in
            guard let self, let chat = layout.allTabs.first(where: { $0.id == id }).flatMap(Self.chat) else {
                return false
            }
            return app.workbench.gift(on: drag)?.goes(to: chat) == true
        }
        group.onDropFiles = { [weak self] urls in
            self?.layout.focus(pane: gid)
            self?.app.workbench.open(files: urls) { self?.open($0) }
        }
        groupViews[gid] = group
        return group
    }

    static func chat(in tab: TabRef) -> String? {
        TabURI.scheme(tab.uri) == "session" ? TabURI.body(tab.uri) : nil
    }

    /// A page's tab over the middle of a chat's pane goes to the chat, when it can have the page.
    private func gift(on drag: NSPasteboard, toChatOf gid: String) -> GroupView.TabGift? {
        guard let front = layout.groups[gid]?.selectedTab, let chat = Self.chat(in: front),
            let page = app.workbench.gift(on: drag), page.goes(to: chat)
        else { return nil }
        let agent = app.session(chat)?.agent, name = app.catalog.name(agent)
        return GroupView.TabGift(
            icon: app.catalog.icon(agent), words: String(localized: "Give this page to \(name)")
        ) { page.give(to: chat) }
    }

    /// Refreshes the strip and the visible content of one group. It must stay cheap, because it runs on every title or
    /// status change.
    func refreshGroup(_ gid: String) {
        guard let group = groupViews[gid], let model = layout.groups[gid] else { return }
        // While the page beside the chats has the keys, no pane there has them.
        let away = app.workbench.webHasKeys && !app.workbench.inOwnWindow(workspaceId)
        let isHere = layout.focused == gid || layout.focused == nil && layout.root?.sessions.first == gid
        group.strip.focused = !away && isHere
        group.strip.zoomed = zoomed == gid || layout.folded != nil
        group.strip.canZoom = (layout.root?.sessions.count ?? 0) > 1 || layout.folded != nil
        let agent = app.catalog.startable.map { _ in app.catalog.defaultAgent(in: worktree) }
        let agentIcon = agent.flatMap { app.catalog.icon($0) }
        group.strip.setNewAgent(
            icon: agentIcon, grey: agentIcon.map(app.agentIcons.grey), name: app.catalog.name(agent))
        if app.workbench.chatPage?.tab == model.selectedTab?.id { app.workbench.letGoOfPage() }
        // Only the visible tab is built: a background agent tab must not wake a paused agent. Nor does a workspace off
        // screen wake a page.
        let visible = model.selectedTab.flatMap {
            view.window == nil && app.workbench.asleep[$0.id] != nil ? nil : content($0)
        }
        let rows = rows(of: model), page = app.workbench.chatPage?.tab
        group.strip.set(Self.disambiguated(rows.strip.map(item), rows.strip), selected: model.selectedTab?.id)
        group.pages.strip.focused = away
        group.pages.show(rows.pages.map(item), chosen: page)
        for strip in group.strips { (strip.lit, strip.pointing) = (litTabs, app.workbench.pointed != nil) }
        // A page with the keys doesn't change which chat you're in.
        let chat = visible as? SwitchingTab, isOther = !isHere && chat?.isChat == true
        group.strip.control = chat?.control
        group.strip.isOther = isOther
        if chat?.isOther != isOther { chat?.isOther = isOther }
        group.show(visible?.view)
        noteShown(model.selectedTab?.id)
        // The pane you're in needs no edge to be found by: what it asks is in front of you.
        let badge = visible?.badge
        group.attention = !group.strip.focused && callsFor(model.selectedTab) ? badge?.attention : nil
        group.breathing = badge?.status == .waiting
        showEdited()
    }

    /// What the strip shows of a tab.
    private func item(_ tab: TabRef) -> TabStrip.Item {
        var item: TabStrip.Item
        if let content = contents[tab.id] {
            item = .init(
                id: tab.id, title: content.title, icon: content.icon, toolTip: content.toolTip,
                edited: content.isEdited, badge: content.badge, sound: (content as? SoundingTab)?.sound)
        } else {
            // The tab isn't built, or was let go of (a hidden terminal), so what it stands for supplies all of this.
            item = placeholder(tab)
            item.badge = app.extensions.tabProvider(for: tab.uri)?.badge?(tab.uri)
        }
        item = openedBy(runLook(item, tab), tab)
        if app.workbench.chatPage?.tab == tab.id { item.line = app.workbench.webHasKeys ? .solid : .dotted }
        return item
    }

    /// Shows unsaved files as the dot in the window's close button (and on their tabs), as in any Mac document app. In
    /// the main window the dot counts every loaded workspace, so switching away from one with unsaved files keeps the
    /// dot (quitting asks).
    func showEdited() {
        let all = app.workbench.mainWindow.flatMap { $0 === view.window ? app.workbench.editedFiles : nil }
        view.window?.isDocumentEdited = !(all ?? editedFiles).isEmpty
    }

    /// Files with unsaved changes in this workspace (asked about on quit; the workspace isn't dropped from memory).
    var editedFiles: [SavableTab] { contents.values.compactMap { $0 as? SavableTab }.filter(\.isEdited) }

    /// The tab's content, made now if it isn't yet (or `made`, a tab's content that comes from elsewhere).
    func content(_ tab: TabRef, made: TabContent? = nil) -> TabContent? {
        if let content = contents[tab.id] { return content }
        let provider = app.extensions.tabProvider(for: tab.uri)
        let woken = app.workbench.asleep.removeValue(forKey: tab.id)
        let content =
            made ?? provider.flatMap { woken?() ?? $0.makeIn?(tab.uri, workspaceId) ?? $0.make(tab.uri) }
            ?? UnavailableTab(uri: tab.uri, app: app)
        contents[tab.id] = content
        let isPage = provider?.isPage == true
        if isPage { app.workbench.pageLooks[tab.id] = TabLook(content) }
        var saved = (content.uri, content.title)   // what the UI state keeps of it
        track(owner: content, now: false) { [weak content] in
            content.map(TabLook.init)
        } changed: { [weak self] look in
            guard let self, let look, let now = layout.allTabs.first(where: { $0.id == tab.id }) else { return }
            if isPage { app.workbench.pageLooks[tab.id] = look }
            if now.uri != look.uri { layout.follow(tab.id, to: look.uri) }   // e.g. the browser navigated
            // A page that stands small shows in the row under its chat's tab while its half is in sight.
            let chat = now.by?.last.flatMap { layout.tab(uri: TabURI.session($0))?.id }
            if let gid = (layout.isSmall(tab.id) ? chat : tab.id).flatMap(layout.group(of:)) { refreshShown(gid) }
            if (look.uri, look.title) != saved {
                saved = (look.uri, look.title)
                app.publishUIState()
            }
        }
        return content
    }

    /// A workspace kept loaded off screen doesn't redraw its strips at each agent's step; it redraws them when it comes
    /// back.
    private func refreshShown(_ gid: String) {
        guard view.window != nil else {
            unshown.insert(gid)
            return
        }
        refreshGroup(gid)
    }
    private func refreshUnshown() {
        reshape()
        let stale = unshown
        unshown = []
        stale.forEach(refreshGroup)
    }

    private func rebuildStart() {
        guard start != nil else { return }
        start?.removeFromSuperview()
        start = nil
        showStart()
    }

    /// A click with ⌘ alone held, which does the same thing in another place (the design system's rule for ⌘).
    static var commandClick: Bool { NSApp.currentEvent?.isClick(with: .command) == true }
    /// What a click on an agent does (the button at the end of the tabs, "+", the empty screen): it starts here, and
    /// with ⌘ held (`elsewhere`) in a new group of this project.
    func startAgent(
        _ agent: String? = nil, prompt: String? = nil, pasted: [String]? = nil,
        elsewhere: Bool = EditorArea.commandClick
    ) {
        guard elsewhere else { return starter.newAgent(agent, prompt: prompt, pasted: pasted) }
        app.workbench.newChatInGroup(
            repo: worktree?.repoId, agent: agent ?? app.catalog.defaultAgent(in: worktree),
            prompt: prompt?.isEmpty == false ? prompt : nil, pasted: pasted)
    }

    private func showStart() {
        guard start == nil, let worktree else { return }
        let startView = StartView(app: app, worktree: worktree)
        startView.onAgent = { [weak self] agent in self?.startAgent(agent) }
        startView.onPrompt = { [weak self] agent, text, pasted in
            self?.startDraft = ""
            self?.startAgent(agent, prompt: text, pasted: pasted)
        }
        startView.draft = startDraft
        startView.onDraft = { [weak self] in self?.startDraft = $0 }
        startView.onOpen = { [weak self] uri in
            if TabURI.runs(uri) { self?.runURI(uri) } else { self?.open(uri) }
        }
        startView.onInstall = { [weak self] m in if let self { app.catalog.install(m, in: self.starter) } }
        start = startView
        view.pin(startView)
        focusSelected(ifFree: true)
    }
}

/// The area's own view. It is told when it leaves its window, and when it comes back into one, so the tabs that changed
/// meanwhile are drawn then.
private final class AreaView: NSView {
    var cameBack: @MainActor () -> Void = {}, left: @MainActor () -> Void = {}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { cameBack() } else { left() }
    }
}
