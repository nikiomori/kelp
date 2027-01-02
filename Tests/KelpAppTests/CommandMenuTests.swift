import AppKit
import Core
import Foundation
import TerminalKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A tab with nothing in it, which stands in for a chat's terminal.
@MainActor private final class EmptyTab: TabContent {
    let uri: String
    let view = NSView()
    var title: String { uri }
    var icon: NSImage? { nil }
    init(_ uri: String) { self.uri = uri }
    func focus() {}
    func close() async -> Bool { true }
}

/// A panel that is one list of three rows, which notes the row each action was about.
@MainActor private final class ListPanel: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    var acted: [Int] = []
    override func loadView() {
        table.addTableColumn(NSTableColumn())
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(act)
        let scroll = NSScrollView()
        scroll.documentView = table
        view = scroll
    }
    func numberOfRows(in tableView: NSTableView) -> Int { 3 }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: "row")
    }
    @objc func act() { acted.append(table.actedRow) }
}

/// Where a command shows: the menu bar and ⇧⌘P, and for the File menu's commands on what is in front, when.
extension OneAtATime {
    @Test(arguments: [0, 3]) func terminalSplitKeepsExistingTabs(count: Int) async throws {
        _ = NSApplication.shared
        let rig = try await AppRig()
        let app = rig.app, main = MainWindowController(app: rig.app)
        defer { withExtendedLifetime(main) { rig.done() } }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        let tabs = (0..<count).map { area.layout.add(TabURI.file("\(rig.repo)/\($0).txt")) }
        let original = area.layout.focused

        app.extensions.run("terminal.splitRight")
        if count > 0 { #expect(area.layout.manual == true) }
        try await waitFor { area.layout.allTabs.count == count + 1 && area.layout.focused != original }
        let terminal = try #require(area.layout.focusedGroup?.selectedTab)
        #expect(app.session(TabURI.body(terminal.uri))?.isTerminal == true)
        #expect(area.layout.focusedGroup?.tabs == [terminal])
        if let original, let right = area.layout.focused {
            #expect(area.layout.groups[original]?.tabs == tabs)
            #expect(area.layout.groups[original]?.selectedTab == tabs.last)
            #expect(area.layout.root == .split(vertical: true, children: [.pane(original), .pane(right)]))

            if count == 3 {
                area.layout.select(try #require(tabs.last).id)
                app.extensions.run("terminal.splitDown")
                area.layout.select(terminal.id)   // focus another pane while the terminal starts
                try await waitFor { area.layout.allTabs.count == count + 2 && area.layout.focused != right }
                let below = try #require(area.layout.focused)
                let left = LayoutNode.split(vertical: false, children: [.pane(original), .pane(below)])
                #expect(area.layout.root == .split(vertical: true, children: [left, .pane(right)]))
                #expect(area.layout.groups[original]?.tabs == tabs)
            }
        } else {
            #expect(area.layout.root?.sessions.count == 1)
        }
    }

    /// Holding ⌘T or ⌘D makes one terminal: the key's repeats make none, the press makes one.
    @Test func holdingTheKeyMakesOneTerminal() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig()
        let app = rig.app, main = MainWindowController(app: rig.app)
        let was = Builtins.currentEvent
        defer {
            Builtins.currentEvent = was
            withExtendedLifetime(main) {}
            rig.done()
        }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        func key(_ command: String, again: Bool) {
            let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                characters: "d", charactersIgnoringModifiers: "d", isARepeat: again, keyCode: 2)
            Builtins.currentEvent = { key }
            app.extensions.run(command)
        }
        let commands = ["terminal.new", "terminal.splitBeside", "terminal.splitRight", "terminal.splitDown"]
        for (made, command) in commands.enumerated() {
            for _ in 0..<3 { key(command, again: true) }
            await mainActorTurns()   // a terminal they began would be asked for by now
            #expect(try await app.get(SessionList()).count == made, "\(command)")
            key(command, again: false)
            #expect(try await waitFor { area.layout.allTabs.count == made + 1 }, "\(command)")
            #expect(try await app.get(SessionList()).count == made + 1, "\(command)")
        }
    }

    /// ⌘D, New Terminal Beside, splits the pane along its long side: below in a pane taller than it is wide, else to
    /// the right. New Terminal to the Right goes right in any pane.
    @Test func newTerminalBesideSplitsAlongThePanesLongSide() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig()
        let app = rig.app, main = MainWindowController(app: rig.app)
        defer { withExtendedLifetime(main) { rig.done() } }
        app.extensions.reload()
        for (width, height, command, goes) in [
            (600.0, 400.0, "terminal.splitBeside", "right"), (400, 400, "terminal.splitBeside", "right"),
            (300, 600, "terminal.splitBeside", "down"), (300, 600, "terminal.splitRight", "right")
        ] {
            let group = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))   // a layout of its own
            app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
            main.showWorkspace(group.id)
            let area = try #require(main.editors.current)
            area.layout.add(TabURI.file("\(rig.repo)/a.txt"))
            let original = try #require(area.layout.focused)
            area.render()
            try #require(area.groupViews[original]).frame.size = CGSize(width: width, height: height)
            app.extensions.run(command)
            try await waitFor { area.layout.allTabs.count == 2 && area.layout.focused != original }
            let new = try #require(area.layout.focused)
            let panes: [LayoutNode] = [.pane(original), .pane(new)]
            #expect(area.layout.root == .split(vertical: goes == "right", children: panes), "\(command), \(width) wide")
        }
    }

    /// The View menu lists New Terminal Beside with ⌘D, then New Terminal to the Right with no key, then New Terminal
    /// Below with ⇧⌘D, so each says what its key does.
    @Test func theViewMenuNamesWhereEachNewTerminalGoes() throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let delegate = AppDelegate(builtins: Builtins.tested)
        delegate.app.extensions.reload()
        delegate.buildMenu()
        let view = try #require(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
        let first = try #require(view.items.firstIndex { $0.title == "New Terminal Beside" })
        let items = view.items[first..<first + 3].map { ($0.title, $0.keyEquivalent, $0.keyEquivalentModifierMask) }
        #expect(items.map(\.0) == ["New Terminal Beside", "New Terminal to the Right", "New Terminal Below"])
        #expect(items.map(\.1) == ["d", "", "D"])   // an upper-case key is ⇧ with it
        #expect(items[0].2 == .command && items[2].2.contains(.command))
    }

    /// Every command the registry has is an item of the menu bar, and every one the menu bar offers now is a row of
    /// ⇧⌘P. A command gets both by being registered, with nothing to add by hand. Show Panel is the one the menu bar
    /// lists another way: once for each panel.
    @Test func everyCommandIsInTheMenuBarAndThePalette() throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let delegate = AppDelegate(builtins: Builtins.tested), app = delegate.app
        app.extensions.reload()
        delegate.buildMenu()
        var items: [String: NSMenuItem] = [:]
        for (item, _) in try #require(NSApp.mainMenu).leaves() {
            if let id = item.identifier?.rawValue { items[id] = item }
        }
        let commands = app.extensions.all.commands
        #expect(!commands.isEmpty, "the built-ins' commands weren't registered")
        #expect(commands.map(\.id).filter { items[$0] == nil } == ["workbench.showPanel"])
        let palette = QuickOpen(app: app)
        palette.commandsOnly = true
        palette.collect()
        let rows = Set(palette.all.filter { $0.kind == "Command" }.map(\.title))
        // Read after the palette, which asks the same question: an item that says what choosing it does (Show Sidebar)
        // has its title by then.
        let offered = commands.compactMap { items[$0.id] }.filter { !$0.isHidden && delegate.validateMenuItem($0) }
        #expect(!offered.isEmpty && offered.map(\.title).filter { !rows.contains($0) } == [])
    }

    /// The Browser menu has what is about web pages. With one in front it has the keys the shell's own items have
    /// elsewhere, and those, which mean something else, make way.
    @Test func theBrowserMenuHasThePagesCommands() throws {
        let rig = try HalvesRig(), before = NSApp.mainMenu
        defer {
            NSApp.mainMenu = before
            rig.see(.chats)
            rig.end()
        }
        rig.delegate.buildMenu()
        let bar = try #require(NSApp.mainMenu), menu = try #require(bar.item(withTitle: "Browser")?.submenu)
        #expect(bar.items.map(\.title).suffix(5) == ["Run", "Browser", "Tools", "Window", "Help"])
        func shown() -> [String] {
            menu.items.prefix(14).map { item in
                if !item.isSeparatorItem { _ = rig.delegate.validateMenuItem(item) }
                return item.title
            }
        }
        #expect(
            shown() == [
                "New Tab", "New Private Tab", "Reopen Closed Tab", "", "Go to Browser", "With a Page", "",
                "Ask an Agent About This Page…", "Reading View", "Translate Page", "", "Reload Page", "Web Inspector",
                ""
            ])
        let run = try #require(bar.leaves().first { $0.item.identifier?.rawValue == "scripts.run" }?.item)
        let reload = try #require(menu.item(withTitle: "Reload Page"))
        #expect(!run.isHidden && run.keyEquivalent == "r" && reload.keyEquivalent.isEmpty)
        rig.see(.both)
        rig.bench.showWeb()
        rig.delegate.followPageMenus(rig.bench.placeInFront)
        #expect(run.isHidden && reload.keyEquivalent == "r" && reload.keyEquivalentModifierMask == .command)
        #expect(shown()[4...5] == ["Go to Agents", "Only the Page"])
        rig.see(.web)
        #expect(shown()[5] == "With the Chat")
        rig.see(.chats)
        rig.delegate.followPageMenus(rig.bench.placeInFront)
        #expect(!run.isHidden && reload.keyEquivalent.isEmpty)
    }

    /// A key the user gave one of its commands stays, at a page and away from it.
    @Test func aPagesCommandKeepsTheUsersKey() throws {
        let rig = try HalvesRig(), before = NSApp.mainMenu
        defer {
            NSApp.mainMenu = before
            rig.end()
        }
        rig.app.settings.apply([SettingKeys.keys.key: .object(["browser.reload": .string("ctrl+cmd+l")])])
        rig.delegate.buildMenu()
        let items = try #require(NSApp.mainMenu).leaves().map(\.item)
        let reload = try #require(items.first { $0.identifier?.rawValue == "browser.reload" })
        for atPage in [true, false] {
            rig.delegate.followPageMenus(atPage)
            #expect(reload.keyEquivalent == "l" && reload.keyEquivalentModifierMask == [.command, .control])
        }
    }

    /// A window of its own that comes in front of a page has the shell's items and keys again.
    @Test func aWindowInFrontOfAPageHasTheShellsKeys() async throws {
        let rig = try HalvesRig(), before = NSApp.mainMenu
        defer {
            NotificationCenter.default.removeObserver(rig.delegate)
            NSApp.mainMenu = before
            rig.see(.chats)
            rig.end()
        }
        rig.see(.web)
        rig.delegate.followMenus()   // which builds it
        func item(_ id: String) throws -> NSMenuItem {
            try #require(NSApp.mainMenu?.leaves().map(\.item).first { $0.identifier?.rawValue == id })
        }
        #expect(try item("scripts.run").isHidden)
        rig.see(.both)
        rig.bench.showWeb()
        rig.bench.moveToOwnWindow("a")
        #expect(!rig.bench.placeInFront)
        let own = try #require(rig.main.editors.ownWindow("a"))
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: own)
        #expect(try await waitFor { try !item("scripts.run").isHidden })
        // What the item says is what it does.
        let both = try item("browser.both")
        _ = rig.delegate.validateMenuItem(both)
        #expect(both.title == "Only the Chat")
        rig.app.extensions.run("browser.both")
        #expect(rig.bench.sight == .chats)
    }

    /// View › Sidebar Blocks lists the sidebar's blocks that can be hidden, in the sidebar's order, ticked while shown.
    /// A click hides or shows one, and the tick follows a change made elsewhere (Settings), though the menu bar is built
    /// once.
    @Test func viewMenuShowsAndHidesTheSidebarsBlocks() throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let delegate = AppDelegate(builtins: Builtins.tested), app = delegate.app
        app.extensions.reload()
        delegate.buildMenu()
        let view = try #require(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
        let header = try #require(view.items.firstIndex { $0.title == "Sidebar Blocks" })
        let blocks = Array(view.items[(header + 1)...].prefix { !$0.isSeparatorItem })
        #expect(blocks.map(\.title) == ["Machines", "Plan Limits", "Bots"])
        func ticked(_ item: NSMenuItem) -> Bool {
            _ = (item.target as? NSMenuItemValidation)?.validateMenuItem(item)
            return item.state == .on
        }
        let machines = Setting("machines.sidebar", true)
        #expect(ticked(blocks[0]))
        _ = (blocks[0].target as? NSObject)?.perform(blocks[0].action)
        #expect(!app.settings[machines] && !ticked(blocks[0]))
        app.settings.set(machines, true)
        #expect(ticked(blocks[0]))
    }

    /// Edit › Secure Keyboard Entry hides typing in every terminal from other apps, as Terminal's does: ticked while
    /// it's on, a click flips it, and the terminals follow the setting.
    @Test func editMenuTurnsSecureKeyboardEntryOnForEveryTerminal() throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let delegate = AppDelegate(builtins: Builtins.tested), app = delegate.app
        app.extensions.reload()
        delegate.buildMenu()
        let edit = try #require(NSApp.mainMenu?.item(withTitle: "Edit")?.submenu)
        let item = try #require(edit.items.first { $0.title == "Secure Keyboard Entry" })
        func ticked() -> Bool {
            _ = (item.target as? NSMenuItemValidation)?.validateMenuItem(item)
            return item.state == .on
        }
        defer {
            app.settings.set(SettingKeys.secureKeyboardEntry, false)
            app.themes.applyColors()
        }
        #expect(!ticked())
        _ = (item.target as? NSObject)?.perform(item.action)
        #expect(app.settings[SettingKeys.secureKeyboardEntry] && ticked())
        app.themes.applyColors()
        #expect(SecureInput.always)
    }

    /// The commands on what is in front are offered only while it is there: none with no screen, the folder's and the
    /// project's on a project's own screen, the chat's and the group's too on a chat in a group, the tabs' while the
    /// focused tab has others beside it or to its right, and the branch's while the folder is on a branch.
    @Test func commandsOnWhatIsInFrontAreOfferedWhileItIsThere() {
        _ = testHome
        _ = NSApplication.shared
        // Listed first, so a chat's tab is this one and no terminal is made for it.
        let chats = Builtin("test.chats", "Chats", "", icon: "doc") { _ in
            Contributions(tabs: [TabProvider(schemes: ["session"]) { EmptyTab($0) }])
        }
        let app = AppModel(builtins: [chats] + Builtins.tested)
        app.extensions.reload()
        let onChat = ["agents.rename", "agents.markUnread", "agents.restart", "agents.fork", "agents.copyContext"]
        let onGroup = ["workspace.renameGroup", "workspace.archiveGroup"]
        let onProject = ["workspace.renameProject", "workspace.removeProject"]
        let onTabs = ["editor.closeOtherTabs", "editor.closeTabsToRight"]
        let onFolder = ["workspace.copyPath"], onBranch = ["git.copyBranchName"]
        func offered() -> [String] {
            (onTabs + onFolder + onBranch + onChat + onGroup + onProject).filter {
                app.extensions.command($0)?.enabled?() == true
            }
        }
        let folder = tmp().path   // a folder that is there, so the project isn't one to locate
        withExtendedLifetime(MainWindowController(app: app)) {   // the workbench holds its window weakly
            app.repos = [Repo(id: "r", name: "Atlas", path: folder)]
            app.worktrees = [
                Worktree(id: "own", repoId: "r", branch: "main", path: folder, createdAt: .distantPast),
                Worktree(id: "group", repoId: "r", branch: "main", path: folder, note: "Group")
            ]
            app.sessions = [Session(id: "s", worktreeId: "group", cwd: folder, command: "claude", agent: "claude")]
            app.workbench.layouts["group"].add(TabURI.session("s"))
            #expect(offered() == [])
            app.workbench.show(workspace: "own")
            #expect(offered() == onFolder + onProject)
            app.workbench.show(workspace: "group")
            #expect(offered() == onFolder + onChat + onGroup + onProject)
            // A second tab, behind the chat's, is beside it and to its right. With that last tab in front, none is to
            // the right, and the tab is no chat.
            let last = app.workbench.layouts["group"].add(TabURI.session("other"), select: false)
            #expect(offered() == onTabs + onFolder + onChat + onGroup + onProject)
            app.workbench.layouts["group"].select(last.id)
            #expect(offered() == ["editor.closeOtherTabs"] + onFolder + onGroup + onProject)
            // The branch is what the daemon pushed for the group's folder. A detached HEAD has none.
            for (branch, offers) in [("main", true), (nil, false)] as [(String?, Bool)] {
                let info = BranchInfo(current: branch, head: "abc1234", local: [], remote: [], merging: false)
                app.land(GitEvent(worktree: app.gitKey("group"), branches: info))
                #expect(offered().contains("git.copyBranchName") == offers)
            }
        }
    }

    /// Mute Notifications, in File and ⌘P, mutes the agent or terminal in front until you unmute it, and then reads
    /// Unmute Notifications, which ends the mute. ⌘P shows it with the bell of a muted row. It is off while the tab in
    /// front is no agent or terminal.
    @Test(arguments: [false, true]) func theCommandMutesTheTabInFrontUntilUnmuted(terminal: Bool) throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let chats = Builtin("test.chats", "Chats", "", icon: "doc") { _ in   // first, so no terminal is made
            Contributions(tabs: [TabProvider(schemes: ["session"]) { EmptyTab($0) }])
        }
        let delegate = AppDelegate(builtins: [chats] + Builtins.tested), app = delegate.app
        app.extensions.reload()
        delegate.buildMenu()
        let item = try #require(
            NSApp.mainMenu?.leaves().map(\.item).first { $0.identifier?.rawValue == "agents.muteTab" })
        func offered() -> String? { delegate.validateMenuItem(item) ? item.title : nil }
        let folder = tmp().path
        let session = Session(
            id: "s", worktreeId: "w", cwd: folder, command: terminal ? "zsh" : "claude",
            agent: terminal ? Session.shellAgent : "claude")
        try withExtendedLifetime(MainWindowController(app: app)) {   // the workbench holds its window weakly
            app.repos = [Repo(id: "r", name: "Atlas", path: folder)]
            app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: folder, createdAt: .distantPast)]
            app.sessions = [session]
            app.workbench.layouts["w"].add(TabURI.session("s"))
            app.workbench.show(workspace: "w")
            #expect(offered() == "Mute Notifications")
            let palette = QuickOpen(app: app)
            palette.commandsOnly = true
            palette.collect()
            let row = try #require(palette.all.first { $0.title == "Mute Notifications" })
            #expect(row.icon == "bell.slash" && row.detail == "File")
            app.extensions.run("agents.muteTab")
            #expect(app.arrangement.mutedUntil(["s"]) == Mutes.forever)
            #expect(offered() == "Unmute Notifications")
            app.extensions.run("agents.muteTab")
            #expect(!Mutes.isMuted(session, in: app))
            let other = app.workbench.layouts["w"].add(TabURI.session("gone"), select: false)
            app.workbench.layouts["w"].select(other.id)
            #expect(offered() == nil)
        }
    }

    /// A search of the commands that finds nothing says so in the list's place, as the line and symbol modes say
    /// theirs. One that finds something has rows and no such line.
    @Test func thePaletteSaysWhenNothingMatches() async throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let delegate = AppDelegate(builtins: Builtins.tested), app = delegate.app
        app.extensions.reload()
        delegate.buildMenu()   // the palette's commands are the menu bar's
        let palette = QuickOpen(app: app)
        palette.build()
        palette.commandsOnly = true
        palette.collect()
        let command = try #require(palette.all.first { $0.kind == "Command" })
        func headings() -> [String] {
            palette.rows.compactMap { if case .heading(let text) = $0 { text } else { nil } }
        }
        palette.field.stringValue = command.title   // a search has no heading here, so its choice is the first row
        palette.filter()
        #expect(try await waitFor { palette.table.selectedRow == 0 })
        palette.field.stringValue = "zzqqxxjj"
        palette.filter()
        #expect(try await waitFor { palette.rows.count == 1 && headings() == ["No matches"] })
        #expect(palette.table.selectedRow == -1, "the line isn't a choice")
        palette.field.stringValue = command.title
        palette.filter()
        #expect(try await waitFor { palette.rows.contains(where: \.isItem) && !headings().contains("No matches") })
    }

    /// ⌥⌘1–9 are the icons of the inspector's row, in its order: the web pages' tabs lead until another panel is
    /// dragged to the front, which is ⌥⌘1 then, and one hidden from the row has no number. A panel's key gives its list
    /// the keys, where Return does what a click on the selected row does; the same command without the menu's word
    /// leaves the keys where they were. VoiceOver hears the number on a panel's icon with the panel's name.
    @Test func aPanelsKeyIsItsIconsPlaceAndGivesItsListTheKeys() async throws {
        _ = testHome
        _ = NSApplication.shared
        let before = NSApp.mainMenu
        defer { NSApp.mainMenu = before }
        let panel = ListPanel()
        let lists = Builtin("test.lists", "Lists", "", icon: "doc") { _ in
            Contributions(panels: [
                PanelSpec(
                    id: "test.list", title: "Test List", icon: "list.bullet", extensionId: "test.lists",
                    badge: { PanelBadge("3") }
                ) { panel }
            ])
        }
        let delegate = AppDelegate(builtins: Builtins.tested + [lists]), app = delegate.app
        app.extensions.reload()
        func numbered() throws -> [String] {
            delegate.buildMenu()
            let items: [NSMenuItem] = try #require(NSApp.mainMenu).leaves().map(\.item).filter { item in
                item.keyEquivalentModifierMask == [.command, .option] && (Int(item.keyEquivalent) ?? 0) > 0
            }
            return items.sorted { $0.keyEquivalent < $1.keyEquivalent }.map {
                $0.title.trimmingCharacters(in: .whitespaces)
            }
        }
        let registered = app.extensions.all.panels
        let tabs = registered.filter { $0.role == .pages }, others = registered.filter { $0.role != .pages }
        #expect(tabs.count == 1)
        #expect(try numbered() == (tabs + others).prefix(9).map { loc($0.title) })
        let first = try #require(others.first)
        app.settings.set(SettingKeys.panelOrder, ["test.list"] + tabs.map(\.id))
        app.settings.set(SettingKeys.hiddenPanels, [first.id])
        defer {
            app.settings.set(SettingKeys.panelOrder, nil)
            app.settings.set(SettingKeys.hiddenPanels, nil)
        }
        let now = try numbered()
        #expect(now.first == "Test List" && !now.contains(loc(first.title)))

        let folder = tmp().path
        let controller = MainWindowController(app: app)
        app.repos = [Repo(id: "r", name: "Atlas", path: folder)]
        app.worktrees = [Worktree(id: "own", repoId: "r", branch: "main", path: folder, createdAt: .distantPast)]
        app.workbench.show(workspace: "own")
        controller.right.item.isCollapsed = false   // open at once: the slide that opens it takes its time
        await mainActorTurns()   // the inspector hears of the project a turn later
        try withExtendedLifetime(controller) {
            let window = try #require(controller.window)
            app.extensions.run("workbench.showPanel", ["panel": .string("test.list")])
            #expect(window.firstResponder !== panel.table)
            app.extensions.run("workbench.showPanel", ["panel": .string("test.list"), "keys": .bool(true)])
            #expect(window.firstResponder === panel.table)
            panel.table.selectRowIndexes([1], byExtendingSelection: false)
            let key = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            panel.table.keyDown(with: key)
            #expect(panel.acted == [1])
            // The number on the panel's icon is said with its name.
            #expect(controller.inspector.buttons.map { $0.accessibilityLabel() }.contains("Test List, 3"))
        }
    }
}

/// ⇧⌘U when no agent needs you.
extension OneAtATime {
    /// With nobody waiting, ⇧⌘U goes back to the agent last prompted, and its menu item says so by name. Anyone who
    /// waits still comes first, and an agent that ended is nowhere to go back to. A turn counts as a prompt only when
    /// an agent's chat went to work from another state.
    @Test func shiftCmdUGoesBackToTheAgentLastPromptedWhenNoneNeedsYou() {
        _ = testHome
        let delegate = AppDelegate(builtins: Builtins.tested), app = delegate.app, bench = app.workbench
        app.repos = [Repo(id: "r", name: "web-shop", path: "/web-shop")]
        app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: "/web-shop")]
        func chat(_ id: String, _ status: AgentStatus, agent: String = "claude") -> Session {
            Session(id: id, worktreeId: "w", cwd: "/", command: agent, agent: agent, status: status, title: "Claude")
        }
        let item = NSMenuItem()
        item.identifier = NSUserInterfaceItemIdentifier("agents.nextNeedingYou")
        func title() -> String {
            _ = delegate.validateMenuItem(item)
            return item.title
        }
        let idle = chat("x", .idle), working = chat("x", .working)
        for (now, was, began) in [
            (working, idle, true), (working, chat("x", .waiting), true),   // a task, or an answer to its question
            (working, working, false), (working, nil, false),   // already at work; started elsewhere
            (chat("x", .done), working, false), (chat("t", .working, agent: "shell"), chat("t", .idle), false)
        ] as [(Session, Session?, Bool)] {
            #expect(Workbench.turnBegan(now, was: was) == began)
        }

        app.upsert(working)
        #expect(bench.needingYouTarget() == nil && title() == "Show Agent Needing You")   // nobody prompted: a beep
        bench.lastPrompted = "x"
        #expect(bench.needingYouTarget()?.session.id == "x" && title() == "Back to Claude · web-shop")
        app.upsert(chat("q", .waiting))
        #expect(bench.needingYouTarget()?.session.id == "q" && title() == "Show Agent Needing You")
        app.upsert(chat("q", .idle))
        app.upsert(chat("x", .exited))
        #expect(bench.needingYouTarget() == nil && title() == "Show Agent Needing You")
    }
}

/// A command for what is in front is offered while something is there and `when` holds for it, and runs on it; with
/// nothing in front it doesn't run.
@MainActor @Test func aCommandForWhatIsInFrontRunsOnIt() {
    for (front, holds, offered) in [(nil, true, false), (7, false, false), (7, true, true)] as [(Int?, Bool, Bool)] {
        var ran: [Int] = []
        let spec = CommandSpec.front(id: "t", title: "T", target: { front }, when: { _ in holds }) { ran.append($0) }
        #expect(spec.enabled?() == offered)
        spec.run([:])
        #expect(ran == (front.map { [$0] } ?? []))
    }
}

/// A held key is its repeats: the press itself isn't, and an event that isn't a key (a click, from a menu) never is.
@MainActor @Test(arguments: [("repeat", true), ("press", false), ("click", false), ("none", false)])
func aHeldKeyIsOnlyItsRepeats(event: String, held: Bool) {
    let key = { (again: Bool) in
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "t", charactersIgnoringModifiers: "t", isARepeat: again, keyCode: 17)
    }
    let click = NSEvent.mouseEvent(
        with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, clickCount: 1, pressure: 1)
    let events = ["repeat": key(true), "press": key(false), "click": click, "none": nil]
    #expect(Builtins.held(events[event] ?? nil) == held)
}
