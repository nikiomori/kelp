import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

extension Builtins {
    /// The shell's own actions (sidebar and inspector, panes, tabs, workspaces, text size, the Run menu, help) as
    /// commands, so the menu bar, Settings › Keyboard, the palette and agents (`kelp run <id>`) reach them the same
    /// way.
    package static let workbench = Builtin(
        "kelp.workbench", "Window & Workbench",
        "Panes, tabs, groups, the sidebar and inspector: the commands of the window.",
        icon: "macwindow", essential: true
    ) { app in
        var contributions = Contributions()
        contributions.commands = [
            CommandSpec(id: "workbench.openSettings", title: "Settings…", key: "cmd+,") { args in
                SettingsWindow.show(
                    app, section: args["section"]?.string, group: args["group"]?.string, row: args["row"]?.string)
            },
            cmd("workbench.openExtensions", "Extensions…") { SettingsWindow.show(app, section: "extensions") },
            cmd("workbench.restartService", "Restart Background Service…") { restartService(app) },
            cmd("workbench.toggleSidebar", "Show Sidebar", "cmd+s") { app.workbench.shell?.toggleSidebarPanel() },
            cmd("workbench.toggleInspector", "Show Inspector", "cmd+e") {
                app.workbench.shell?.toggleInspectorPanel()
            },
            cmd("workbench.toggleFocusMode", "Focus Mode", "ctrl+cmd+z") { app.workbench.shell?.toggleFocusMode() },
            // Brings the row you're on back into the sidebar's view and lights it, as the capsule at the list's edge
            // does once that row scrolled out. No key of its own.
            cmd("view.revealCurrentGroup", "Reveal Current Group") { app.workbench.shell?.sidebar.revealCurrent() },
            // Moves the screen you're on into a window of its own. The window's close button puts it back.
            .front(
                id: "workbench.ownWindow", title: "Open in Own Window", target: { app.workbench.workspaceId },
                when: { !app.workbench.inOwnWindow($0) }
            ) { app.workbench.moveToOwnWindow($0) },
            CommandSpec(
                id: "workbench.saveTemplate", title: "Save Layout as Template…",
                enabled: { !app.workbench.tabURIs.isEmpty }
            ) { _ in
                if let id = app.workbench.workspaceId { Task { await LayoutTemplates(app: app).save(from: id) } }
            },
            CommandSpec(id: "workbench.showPanel", title: "Show Panel") { args in
                // Only the menu bar asks for the keys: an agent that shows a panel leaves them where the user types.
                guard let panel = args["panel"]?.string else { return }
                app.workbench.shell?.showInspector(panel: panel, keys: args["keys"]?.bool == true)
            },
            cmd("workbench.commandPalette", "Command Palette…", "shift+cmd+p") {
                app.quickOpen.show(commandsOnly: true)
            },
            cmd("workbench.scratch", "New Chat Without Project", "ctrl+opt+cmd+k") { app.noProject.newChat() },
            // The button in Settings › Notifications. macOS shows the banner, or Kelp says where notifications are
            // turned off.
            cmd("notifications.test", "Send Test Notification") {
                app.notifier?.sendTest { ok in
                    if !ok {
                        Banner.show(
                            String(localized: "Turned off for Kelp in System Settings › Notifications."), style: .error)
                    }
                }
            },
            // A banner's ✕ shows only under the pointer, so the keyboard closes one from the menu or the palette. It
            // has no key of its own, because any key would be taken from the terminal.
            CommandSpec(
                id: "workbench.dismissBanner", title: "Dismiss Banner", menu: "View", enabled: { Banner.showing }
            ) { _ in
                Banner.dismissTop()
            },
            cmd("view.biggerText", "Bigger Text", "cmd+plus", keywords: ["zoom in", "font size"]) { zoomText(app, 1) },
            cmd("view.smallerText", "Smaller Text", "cmd+-", keywords: ["zoom out", "font size"]) { zoomText(app, -1) },
            cmd("view.defaultTextSize", "Default Text Size", "cmd+0", keywords: ["zoom reset", "font size"]) {
                zoomText(app, nil)
            },
            switchAppearance(app),
            // One pane beside a page has the window to itself, as a page does.
            cmd("view.maximizePane", "Maximize Pane", "shift+cmd+return") {
                let bench = app.workbench, area = bench.isZoomed ? nil : bench.editor
                if let area, area.canZoom { area.toggleZoom() } else { bench.toggleZoom() }
            },
            cmd("view.equalizePanes", "Equalize Panes") { editor(app)?.equalizePanes() },
            cmd("view.nextPane", "Next Pane", "cmd+]") { editor(app)?.focusGroup(1) },
            cmd("view.previousPane", "Previous Pane", "cmd+[") { editor(app)?.focusGroup(-1) },
            // ⌥⌘ arrows, as Ghostty moves between splits
            cmd("view.paneLeft", "Pane on the Left", "opt+cmd+left") { app.workbench.go(toward: .minX) },
            cmd("view.paneRight", "Pane on the Right", "opt+cmd+right") { app.workbench.go(toward: .maxX) },
            cmd("view.paneAbove", "Pane Above", "opt+cmd+up") { app.workbench.go(toward: .maxY) },
            cmd("view.paneBelow", "Pane Below", "opt+cmd+down") { app.workbench.go(toward: .minY) },
            cmd("editor.nextTab", "Next Tab", "shift+cmd+]") { editor(app)?.cycleTab(1) },
            cmd("editor.previousTab", "Previous Tab", "shift+cmd+[") { editor(app)?.cycleTab(-1) },
            // ⌘W closes the focused tab. In a workspace with nothing open, it closes the workspace itself. In a
            // server's or machine's own window, or in a Mini window, it closes that window, as its close button does.
            // On a screen of its own (Agents Overview), it closes that.
            cmd("editor.closeTab", "Close Tab", "cmd+w") {
                if let page = app.workbench.keyPageWindow { return page.closed() }
                if let mini = app.workbench.keyMini { return mini.closeAsking() }
                if app.workbench.editor == nil, let page = app.workbench.page, app.workbench.screens.contains(page) {
                    return app.workbench.close(screen: page)
                }
                guard let area = editor(app) else { return }
                if area.focusedContent == nil, let worktree = area.worktree {
                    WorkspaceActions(app).close(worktree)
                } else {
                    area.closeFocusedTab()
                }
            },
            cmd("editor.reopenTab", "Reopen Closed Tab", "shift+cmd+t", keywords: ["undo close", "last tab"]) {
                WorkspaceActions(app).reopenClosed()
            },
            cmd("workspace.new", "New Chat", "cmd+n") { app.workbench.askNewChat() },
            cmd("workspace.newChatInGroup", "New Chat in New Group") { app.workbench.newChatInGroup() },
            cmd("workspace.newGroup", "New Group", "shift+cmd+n") { app.workbench.newGroup() },
            cmd("workspace.newBranch", "New Group on Branch", "ctrl+cmd+n") { app.workbench.newBranch() },
            cmd("workspace.newBranchAsking", "New Group on Branch…", "opt+ctrl+cmd+n") {
                app.workbench.newBranchAsking()
            },
            cmd("workspace.addProject", "Add Project…", "cmd+o") { app.workbench.addProject() },
            cmd("workspace.cloneRepository", "Clone Repository…") { CloneSheet.show(app) },
            cmd("workspace.addRemote", "Open over SSH…") { RemoteSheet.show(app) },
            cmd("workspace.revealInFinder", "Reveal in Finder", "opt+cmd+r") { WorkspaceActions(app).revealCurrent() },
            cmd("workspace.close", "Close Group", "shift+cmd+w") {
                if let worktree = editor(app)?.worktree { WorkspaceActions(app).close(worktree) }
            },
            // ⌃Tab walks the workspaces used last (⌃⇧Tab: `{"by": -1}`).
            CommandSpec(id: "workspace.switch", title: "Recent Screens", key: "ctrl+tab") { args in
                app.switcher.step(args["by"]?.int ?? 1)
            },
            cmd("workspace.next", "Next Group", "ctrl+cmd+down") { app.workbench.showWorkspace(offset: 1) },
            cmd("workspace.previous", "Previous Group", "ctrl+cmd+up") { app.workbench.showWorkspace(offset: -1) },
            // Back and forward through the workspaces you visited.
            cmd("workspace.back", "Back", "ctrl+cmd+left") { app.workbench.goBack(-1) },
            cmd("workspace.forward", "Forward", "ctrl+cmd+right") { app.workbench.goBack(1) },
            cmd("help.guide", "How Kelp Works", "cmd+?") {
                app.workbench.open(TabURI.file(Help.file(app.extensions).path))
            },
            cmd("help.extensionGuide", "Writing Extensions") {
                app.workbench.open(TabURI.file(ExtensionRegistry.userDir.appendingPathComponent("EXTENSIONS.md").path))
            },
            cmd("help.copyDebugInfo", "Copy Debug Info") { DebugInfo.copy(app) }
        ]
        contributions.commands += frontCommands(app)
        // Like VS Code's openEditorAtIndex1…9: one id per number, so each can be rebound.
        contributions.commands += (1...9).map { number in
            cmd("editor.tab.\(number)", "Tab \(number)", "cmd+\(number)") { editor(app)?.selectTab(index: number - 1) }
        }
        contributions.commands += (1...9).map { number in
            cmd("workspace.select.\(number)", "Group \(number)", "ctrl+\(number)") {
                // With ⌃Tab's list open, the number picks a row of the list, because the menu may get ⌃1–9 before
                // the list's own keys do.
                if app.switcher.isOpen {
                    app.switcher.pick(number)
                } else {
                    app.workbench.showWorkspace(number: number)
                }
            }
        }
        return contributions
    }

    /// The commands on what is in front: the focused tab's neighbours, the chat of that tab, the group on screen, its
    /// folder and its project. Each does what a right-click does (on the tab, on the window bar's folder, on the row
    /// in the sidebar), so the menu bar, the palette and a key of your own reach it too. None has a key of its own,
    /// and each is unavailable while there is no such thing in front (run anyway, as `kelp run` can, it beeps).
    private static func frontCommands(_ app: AppModel) -> [CommandSpec] {
        let agents = AgentActions(app), workspaces = WorkspaceActions(app)
        return [
            .front(id: "editor.closeOtherTabs", title: "Close Other Tabs", target: { tabsBesideFocused(app) }) {
                app.workbench.editor?.closeTabs($0)
            },
            .front(
                id: "editor.closeTabsToRight", title: "Close Tabs to the Right",
                target: { tabsBesideFocused(app, toRight: true) }
            ) { app.workbench.editor?.closeTabs($0) },
            .front(id: "workspace.copyPath", title: "Copy Project Path", target: { app.workbench.editor?.worktree }) {
                WorkspaceActions.copyPath($0.path)
            },
            .front(id: "agents.rename", title: "Rename Chat…", target: { chatInFront(app) }) { agents.rename($0.id) },
            .front(
                id: "agents.markUnread", title: "Mark Chat as Unread", target: { chatInFront(app) },
                when: { !$0.unread }
            ) { agents.markUnread($0.id) },
            muteTab(app),
            .front(id: "agents.restart", title: "Restart Agent", target: { chatInFront(app) }) {
                agents.restart($0.id)
            },
            .front(
                id: "agents.fork", title: "Fork Chat", target: { chatInFront(app) }, when: { agents.canFork($0.id) }
            ) { agents.fork($0.id) },
            .front(id: "agents.copyContext", title: "Copy Chat Context", target: { chatInFront(app) }) {
                agents.copyContext($0.id)
            },
            .front(id: "workspace.renameGroup", title: "Rename Group…", target: { groupInFront(app) }) {
                renameInSidebar(app, $0.id)
            },
            .front(id: "workspace.archiveGroup", title: "Archive Group", target: { groupInFront(app) }) {
                workspaces.archive($0)
            },
            // Only a group in a worktree of its own has a folder and branch to delete, as its heading's menu has it.
            .front(
                id: "workspace.deleteGroup", title: "Delete Folder & Branch…", target: { groupInFront(app) },
                when: { $0.path != app.repo($0.repoId)?.path }
            ) { workspaces.delete($0) },
            // A project whose folder is missing can only be located or removed, as its row's menu has it.
            .front(
                id: "workspace.renameProject", title: "Rename Project…", target: { projectInFront(app) },
                when: { !app.missingFolders.contains($0.path) }
            ) { renameInSidebar(app, $0.id, project: true) },
            .front(
                id: "workspace.removeCleanWorktrees", title: "Remove Clean Worktrees…", target: { projectInFront(app) },
                when: { !app.missingFolders.contains($0.path) && WorkspaceActions.cleansWorktrees($0) }
            ) { workspaces.removeCleanWorktrees($0) },
            .front(id: "workspace.removeProject", title: "Remove Project…", target: { projectInFront(app) }) {
                workspaces.removeProject($0)
            }
        ]
    }

    /// The other tabs of the focused tab's pane, or with `toRight` only those after it. It is nil when there are none.
    private static func tabsBesideFocused(_ app: AppModel, toRight: Bool = false) -> [TabRef]? {
        guard let area = app.workbench.editor, let tab = area.layout.focusedGroup?.selectedTab else { return nil }
        let tabs = area.tabs(beside: tab.id, toRight: toRight)
        return tabs.isEmpty ? nil : tabs
    }

    /// The agent or terminal whose tab has the focus on the screen in front. It is nil on a file or a page, and while
    /// no workspace has the keyboard (a server's page is over it).
    static func sessionInFront(_ app: AppModel) -> Session? {
        guard let uri = app.workbench.editor?.layout.focusedGroup?.selectedTab?.uri, TabURI.scheme(uri) == "session"
        else { return nil }
        return app.session(TabURI.body(uri))
    }

    /// The chat whose tab has the focus on the screen in front. It is nil on a terminal too.
    private static func chatInFront(_ app: AppModel) -> Session? {
        sessionInFront(app).flatMap { $0.isChat ? $0 : nil }
    }

    /// Mute Notifications for the agent or terminal in front, until you unmute it; once it is muted, Unmute
    /// Notifications (`AppDelegate.validateMenuItem` names which). It mutes what its tab's menu mutes, but plainly,
    /// with no submenu of how long, so a key can do it.
    private static func muteTab(_ app: AppModel) -> CommandSpec {
        var command = CommandSpec.front(
            id: "agents.muteTab", title: "Mute Notifications", target: { sessionInFront(app) }
        ) { app.arrangement.mute([$0.id], until: app.arrangement.mutedUntil([$0.id]) == nil ? Mutes.forever : nil) }
        command.palette = ({ "" }, "bell.slash")   // the bell the muted row shows; the line stays the menu's name
        return command
    }

    /// The group on screen. It is nil on a project's own screen, which is no group and can't be renamed or archived.
    private static func groupInFront(_ app: AppModel) -> Worktree? {
        app.workbench.editor?.worktree.flatMap { app.groupName($0) == nil ? nil : $0 }
    }

    /// The project of the screen in front. It is nil on the No Project screen, which is Kelp's own and has nothing to
    /// rename or remove.
    private static func projectInFront(_ app: AppModel) -> Repo? {
        app.repo(app.workbench.editor?.worktree?.repoId).flatMap { NoProject.holds($0) ? nil : $0 }
    }

    /// Starts the sidebar's own rename of a group's row, or with `project` of its project's row. The row has to be in
    /// sight first. The main window comes forward when the group is in a window of its own, and a sidebar that is away
    /// comes in as the inspector does when one of its panels is asked for. It beeps when the list has no such row.
    private static func renameInSidebar(_ app: AppModel, _ id: String, project: Bool = false) {
        guard let window = app.workbench.shell else { return }
        window.window?.makeKeyAndOrderFront(nil)
        let rename: @MainActor @Sendable () -> Void = {
            if !window.sidebar.startRename(id, project: project) { NSSound.beep() }
        }
        guard window.hides(window.left) else { return window.slide([(window.left, false)], then: rename) }
        window.peek(window.left)
        rename()
    }

    /// Zooms what is in front of the user: a picture or a PDF there, or else terminal and editor text together, like a
    /// browser. The settings stay the one source of the text's sizes.
    private static func zoomText(_ app: AppModel, _ step: Double?) {
        if app.workbench.focusedContent?.zoomContent(by: step) == true { return }
        let settings = app.settings
        for setting in [SettingKeys.terminalFontSize, SettingKeys.editorFontSize] {
            settings.set(setting.key, .double(step.map { min(40, max(8, settings[setting] + $0)) } ?? setting.fallback))
        }
    }

    /// Switch to Dark (or Light) Appearance, while the theme is Match System. Its title says where it goes
    /// (`AppDelegate.validateMenuItem`).
    private static func switchAppearance(_ app: AppModel) -> CommandSpec {
        var command = CommandSpec(
            id: "view.switchAppearance", title: "Switch to Dark Appearance", enabled: { app.themes.chosen == "auto" }
        ) { _ in app.themes.switchAppearance() }
        command.keywords = ["dark mode", "light mode"]
        command.palette = (
            { String(localized: "Until you switch back; Match System stays chosen") }, "circle.lefthalf.filled"
        )
        return command
    }

    /// Restarts the service. A kelpd that runs itself again in place keeps every agent running, so nothing is asked. An
    /// older kelpd ends them.
    private static func restartService(_ app: AppModel) {
        Task {
            let refusal: String
            do {
                try await app.daemon.upgrade()
                return
            } catch { refusal = AppModel.message(error) }
            // The reason it can't keep the agents (an older kelpd, a session it can't hand over) comes first.
            let detail =
                refusal + "\n\n"
                + String(localized: "Running agent sessions end. Projects, history and settings are kept.")
            if await confirm(
                String(localized: "Restart the background service?"), detail: detail,
                action: String(localized: "Restart"))
            {
                await app.daemon.restart()
            }
        }
    }
}
