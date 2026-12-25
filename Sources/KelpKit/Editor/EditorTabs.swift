import Agents
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// Opening, selecting, cycling, splitting and closing tabs.
extension EditorArea {
    // MARK: tabs

    /// Selects a tab. `focus: false` shows the tab but leaves the keys where they are (a click in the Files tree).
    func select(_ tab: String, focus: Bool = true) {
        let old = layout.focused
        layout.select(tab)
        if zoomed != nil, staying == nil { zoomed = layout.focusedGroup?.id }   // the pane of what was chosen
        reshape()
        if let old, old != layout.focused { refreshGroup(old) }
        if let gid = layout.group(of: tab) {
            refreshGroup(gid)
            app.workbench.chose(tab: tab, in: workspaceId)   // Back comes here
        }
        if focus { focusSelected() }
    }

    /// Runs what a `terminal:` or `agent:` URI says. Only Kelp's own code calls this (`ArchitectureTests`), never with
    /// a URL that came from elsewhere; those go through `open`, which only shows things.
    func runURI(_ uri: String, split: SplitDirection? = nil, focus: Bool = true) {
        let components = URLComponents(string: uri)
        func value(_ name: String) -> String? { components?.queryItems?.first { $0.name == name }?.value }
        if TabURI.scheme(uri) == "agent" {
            starter.newAgent(
                components?.path.isEmpty == false ? components?.path : nil, prompt: value("prompt"), split: split,
                focus: focus)
        } else if let name = value("tmux") {
            starter.newTmux(name, split: split, focus: focus)
        } else {
            starter.run(command: value("cmd"), title: value("title"), split: split, focus: focus)
        }
    }

    /// Returns a path as the disk has it (/tmp/x is /private/tmp/x), so one file has one tab however it was reached. A
    /// path that isn't there (yet) comes back as given.
    static func realPath(_ path: String) -> String { Paths.real(path) ?? path }

    /// Opens a URI in the focused group (or a new group to the right / below), reusing a tab already showing it. It
    /// only shows things, because callers hand it links from a forge or a tracker, and one saying `terminal:?cmd=…`
    /// must start nothing.
    @discardableResult
    func open(
        _ uri: String, split: SplitDirection? = nil, focus: Bool = true, beside pane: String? = nil,
        reuse: Bool = true
    ) -> TabRef? {
        guard !TabURI.runs(uri) else { return nil }
        // A page already open stays where it is, even when asked for beside you, because a second click must not move
        // it.
        if reuse, let tab = layout.pageTab(for: uri) {
            select(tab.id, focus: focus)
            return tab
        }
        // For a file already open (at another line, or by another path to it), use that tab and move it to the line
        // asked for.
        if reuse, layout.tab(uri: uri) == nil, let tab = layout.fileTab(sameFileAs: uri, real: Self.realPath) {
            select(tab.id, focus: focus)
            if let line = TabURI.filePath(uri).line { contents[tab.id]?.goTo(line: line) }
            return tab
        }
        // A terminal split keeps its original pane even if focus moved while the shell started.
        let preferredPane = pane.flatMap { layout.groups[$0]?.id ?? layout.focusedGroup?.id }
        if reuse, let tab = layout.tab(uri: uri) {   // already open (maybe added by reconcile a moment ago)
            if let split, let gid = preferredPane ?? layout.group(of: tab.id) {
                if preferredPane != nil { zoomed = nil }
                layout.split(tab.id, from: gid, vertical: split == .right, before: false)
                arrange()
                render()
            }
            select(tab.id, focus: focus)
            return tab
        }
        if TabURI.scheme(uri) != "session", app.extensions.tabProvider(for: uri) == nil {
            if let url = URL(string: uri), url.scheme?.hasPrefix("http") == true {
                PreviewLinks.openOutside(url)
                return nil
            }   // browser extension off
        }
        var target = preferredPane ?? layout.focusedGroup?.id
        if let split, let focused = target {
            target = layout.newGroup(beside: focused, vertical: split == .right)
            zoomed = nil
        }
        let tab = layout.add(uri, to: target)
        arrange()
        render()
        select(tab.id, focus: focus)
        return tab
    }

    /// Opens a tab that is already made (a Mini window's file) in the focused group, as it is: its edits, cursor and
    /// undo come along. Returns false when a tab here shows that file already; that tab is selected, and `content`
    /// stays where it was.
    func adopt(_ content: TabContent) -> Bool {
        if let tab = layout.fileTab(sameFileAs: content.uri, real: Self.realPath) {
            select(tab.id, focus: true)
            return false
        }
        let tab = layout.add(content.uri, to: layout.focusedGroup?.id)
        _ = self.content(tab, made: content)
        arrange()
        render()
        select(tab.id, focus: true)
        return true
    }

    /// Shows what an agent or a script asks for (`kelp open` without `--focus`). The pane you're in stays yours, and so
    /// do the keys. Only a tab that lands on top of what you were looking at takes the keys, because nothing else is
    /// left to type in. In the one pane beside a web page, so does what is `forYou` to see, and an agent's commands and
    /// pages stay behind your chat.
    @discardableResult
    func showAside(_ uri: String, split: SplitDirection? = nil, reuse: Bool = true, forYou: Bool = false) -> TabRef? {
        let typing = (view.window?.firstResponder as? NSView)?.isDescendant(of: view) == true
        let yours = layout.focusedGroup?.selectedTab?.id
        let noted = app.workbench.history
        let onTop = forYou && zoomed == nil && app.workbench.hasOnePane(workspaceId)
        staying = onTop ? nil : yours
        defer { staying = nil }
        let tab = open(uri, split: split, focus: false, reuse: reuse)
        if !onTop, let yours, let gid = layout.group(of: yours), layout.groups[gid]?.selected == yours,
            gid != layout.focused
        {
            app.workbench.history = noted   // you didn't choose the tab beside yours: Back doesn't go to it
            let shown = layout.focused
            layout.focused = gid
            shown.map(refreshGroup)
            refreshGroup(gid)
        }
        if typing { focusSelected() }   // a new pane rebuilds the area, which takes the keys from the terminal
        return tab
    }

    func closeTab(_ id: String, remember: Bool = true) { Task { await closeTabAsking(id, remember: remember) } }

    /// Closes the tab once the tab agrees (its questions are awaited sheets), and returns false when it stays. With
    /// `remember`, ⇧⌘T can bring it back; pass false when Kelp itself took it away (a finished commit's tab, a run
    /// started over).
    @discardableResult
    func closeTabAsking(_ id: String, remember: Bool = true) async -> Bool {
        guard closing.insert(id).inserted else { return false }
        defer { closing.remove(id) }
        let uri = layout.allTabs.first { $0.id == id }?.uri ?? ""
        let sid = TabURI.scheme(uri) == "session" ? TabURI.body(uri) : nil
        // A tab not built yet (in the background since launch) closes all the same; closing an agent's tab ends its
        // session.
        if let content = contents[id] {
            guard await content.close() else { return false }
        } else if let close = app.extensions.tabProvider(for: uri)?.closeUnbuilt, await !close(uri) {
            return false
        }
        guard layout.allTabs.contains(where: { $0.id == id }) else { return true }   // gone while it asked (its workspace closed)
        if remember { rememberClosing(id) }
        drop(id, session: sid)
        if layout.allTabs.isEmpty { WorkspaceActions(app).emptied(workspaceId) }
        return true
    }

    /// Removes the tab from the layout without asking what it showed (closing asked already, and hiding keeps it
    /// running). A session's tab doesn't come back with the daemon's next update.
    func drop(_ id: String, session sid: String? = nil) {
        let sid =
            sid
            ?? layout.allTabs.first { $0.id == id }.flatMap {
                TabURI.scheme($0.uri) == "session" ? TabURI.body($0.uri) : nil
            }
        if let sid { closed.insert(sid) }
        contents[id] = nil
        app.workbench.pageLooks[id] = nil
        app.workbench.asleep[id] = nil
        layout.remove(id)
        if layout.allTabs.isEmpty {
            let manual = layout.manual
            layout = WorkspaceLayout()
            layout.manual = manual
        }
        arrange()
        render()
        if !app.workbench.placeInFront { focusSelected() }   // one that ends by itself leaves the web page its keys
    }

    /// The sessions being looked at. A finished agent counts as read after a second on screen among these (`Glances`).
    var attendedSessions: [String] {
        layout.attendedTabs(zoomed: alone).map(\.uri).filter { TabURI.scheme($0) == "session" }.map(TabURI.body)
    }

    var focusedContent: TabContent? { layout.focusedGroup?.selectedTab.flatMap { contents[$0.id] } }

    func closeFocusedTab() { if let tab = layout.focusedGroup?.selectedTab { closeTab(tab.id) } }

    func selectTab(index: Int) {
        guard let group = layout.focusedGroup, group.tabs.indices.contains(index) else { return }
        select(group.tabs[index].id)
    }
    func cycleTab(_ offset: Int) { if let id = layout.tab(cycling: offset) { select(id) } }

    func focusGroup(_ offset: Int) {
        zoomed = nil
        if let id = layout.tabInGroup(cycling: offset) { select(id) }
    }
    /// ⌥⌘ arrows: focuses the pane on that side of the focused one, the nearest by center (Ghostty's goto_split).
    func focusGroup(toward edge: NSRectEdge) {
        guard let cur = layout.focusedGroup?.id, let from = groupViews[cur], from.window != nil else { return }
        var others: [String: CGRect] = [:]
        for (id, pane) in groupViews where id != cur && pane.window != nil {
            others[id] = pane.convert(pane.bounds, to: nil)
        }
        guard
            let gid = WorkspaceLayout.nearestPane(
                from: from.convert(from.bounds, to: nil), among: others, toward: edge),
            let tab = layout.groups[gid]?.selectedTab
        else {
            NSSound.beep()
            return
        }
        select(tab.id)
    }

    /// Moves the tab into a new group to the right / below when another tab can stay behind.
    private func splitTab(_ id: String, _ dir: SplitDirection) {
        guard let group = layout.group(of: id), (layout.groups[group]?.tabs.count ?? 0) > 1 else { return }
        zoomed = nil
        arrangedByHand()
        layout.split(id, from: group, vertical: dir == .right, before: false)
        render()
        focusSelected()
    }

    /// Arranges agents side by side, the default: each running agent gets a pane of its own, and terminals, commands,
    /// files and paused or ended agents share one more pane (a paused agent that is shown would wake). It runs as tabs
    /// come and go, and returns true if panes moved.
    @discardableResult
    func arrange() -> Bool {
        guard layout.manual != true else { return false }
        let agents = layout.allTabs.filter { tab in
            guard TabURI.scheme(tab.uri) == "session", let session = app.session(TabURI.body(tab.uri)) else {
                return false
            }
            return session.isAgent && session.status != .exited && session.status != .paused
        }
        let old = layout
        layout.tile(agents.map(\.id))
        return layout != old
    }

    /// The title bar's button and ⌃⌘T: puts agents side by side, or every tab back in one pane, which is then arranged
    /// by hand.
    func toggleSideBySide() {
        let on = layout.manual == true || app.workbench.hasOnePane(workspaceId)
        zoomed = nil
        layout.manual = on ? nil : true
        layout.allBesidePage = on && app.workbench.isTight(workspaceId) ? true : nil
        if on { arrange() } else { layout.tile([]) }
        render()
        focusSelected()
    }

    /// Called after a split or a tab dragged to another pane. From then on the panes stay as the user puts them, and
    /// agents no longer tile. The panes out of sight beside a web page don't come along: theirs become tabs of the one
    /// in sight.
    func arrangedByHand() {
        guard layout.manual != true else { return }
        if app.workbench.hasOnePane(workspaceId) { layout.tile([]) }
        layout.manual = true
    }

    func tabMenu(_ id: String) -> NSMenu {
        let menu = NSMenu()
        if let uri = layout.allTabs.first(where: { $0.id == id })?.uri,
            let items = app.extensions.tabProvider(for: uri)?.menu
        {
            items(menu, uri, workspaceId) { [weak self] in self?.open($0, split: .right) }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
        }
        if !tabs(beside: id).isEmpty {
            menu.add(String(localized: "Move Tab to New Pane on the Right")) { [weak self] in
                self?.splitTab(id, .right)
            }
            menu.add(String(localized: "Move Tab to New Pane Below")) { [weak self] in self?.splitTab(id, .down) }
            menu.addItem(.separator())
        }
        // A run's tab can go into the Run menu, where the run keeps going and the menu brings its output back.
        if let uri = layout.allTabs.first(where: { $0.id == id })?.uri, TabURI.scheme(uri) == "session",
            let session = app.session(TabURI.body(uri)), session.status != .exited
        {
            app.extensions.all.runs?.tabMenu(menu, session)
        }
        menu.add(String(localized: "Close Tab")) { [weak self] in self?.closeTab(id) }
        func close(_ title: String, _ gone: [TabRef]) {
            guard !gone.isEmpty else { return }
            menu.add(title) { [weak self] in self?.closeTabs(gone) }
        }
        close(String(localized: "Close Other Tabs"), tabs(beside: id))
        close(String(localized: "Close Tabs to the Right"), tabs(beside: id, toRight: true))
        menu.addItem(.separator())
        menu.addChoiceMenu(SettingKeys.tabWidth, app, title: String(localized: "Tab Width"))
        menu.addChoiceMenu(SettingKeys.tabHeight, app, title: String(localized: "Tab Height"))
        return menu
    }

    /// The other tabs of the pane that tab `id` is in, or with `toRight` only those after it. Close Other Tabs and
    /// Close Tabs to the Right take these, from a tab's own menu and as commands on the focused tab.
    func tabs(beside id: String, toRight: Bool = false) -> [TabRef] {
        let all = layout.group(of: id).flatMap { layout.groups[$0]?.tabs } ?? []
        return toRight ? Array(all.drop { $0.id != id }.dropFirst()) : all.filter { $0.id != id }
    }

    /// Builds the "+" menu in the empty workspace's order (`NewTabChoices`): the agents, what opens, what runs, then
    /// Make.
    func newTabMenu(group: String?) -> NSMenu {
        let app = self.app
        let focus: @MainActor () -> Void = { [weak self] in if let group { self?.layout.focused = group } }
        let menu = NSMenu()
        let agents = NewTabChoices.agents(app, in: worktree), def = app.catalog.defaultAgent(in: worktree)
        menu.addItem(.sectionHeader(title: String(localized: "Agents")))
        let notes = app.extensions.all.plans?.notes() ?? [:]
        let shown = agents.prefix(NewTabChoices.shown), rest = agents.dropFirst(NewTabChoices.shown)
        func agentItem(_ agent: AgentManifest, in menu: NSMenu, column: CGFloat, alternates: CGFloat) {
            let item = menu.add(agent.name) { [weak self] in
                focus()
                self?.startAgent(agent.id)
            }
            item.toolTip = String(localized: "⌘-click: in a new group")
            item.show(app.catalog.icon(agent.id))
            if let note = notes[agent.id] {
                item.attributedTitle = NSMenuItem.titleWithNote(
                    agent.name, note: note.text, column: column, noteColor: note.color)
            }
            if agent.id == def, let shortcut = NewTabChoices.defaultKey(app) {
                item.keyEquivalent = shortcut.key
                item.keyEquivalentModifierMask = shortcut.mods.flags
            }
            menu.addNewGroupAlternate(of: item, agent: agent.name, column: alternates) { [weak self] in
                self?.startAgent(agent.id, elsewhere: true)
            }
        }
        func columns(_ agents: some Collection<AgentManifest>) -> (CGFloat, CGFloat) {
            (
                NSMenuItem.noteColumn(agents.map(\.name)),
                NSMenuItem.noteColumn(agents.map { NSMenu.inNewGroup($0.name) })
            )
        }
        let (column, alternates) = columns(shown)
        for agent in shown { agentItem(agent, in: menu, column: column, alternates: alternates) }
        if agents.isEmpty {
            // The start page's words, in a menu's Title Case.
            menu.addItem(withTitle: String(localized: "No Agent Found on This Mac"), action: nil, keyEquivalent: "")
                .isEnabled = false
        }
        if !rest.isEmpty {
            let sub = NSMenu(), (column, alternates) = columns(rest)
            for agent in rest { agentItem(agent, in: sub, column: column, alternates: alternates) }
            let item = menu.addItem(withTitle: String(localized: "Other Agents"), action: nil, keyEquivalent: "")
            item.show(.symbol("ellipsis.circle"))
            item.submenu = sub
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: String(localized: "Open")))
        let open = NewTabChoices.open(app, app.worktree(workspaceId)) { [weak self] in self?.starter.newTerminal() }
        for choice in open { menu.add(choice, before: focus) }
        let run = app.extensions.all.runs?.choices(workspaceId) ?? []
        if !run.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: String(localized: "Run")))
            for choice in run { menu.add(choice) }
        }
        if !agents.isEmpty {
            menu.addItem(.separator())
            let sub = NSMenu()
            Make.addItems(to: sub, heading: false) { [weak self] line in
                focus()
                self?.starter.newAgent(prompt: line, draft: true)
            }
            let item = menu.addItem(withTitle: String(localized: "Make"), action: nil, keyEquivalent: "")
            item.show(.symbol("doc.text"))
            item.submenu = sub
        }
        return menu
    }

}
