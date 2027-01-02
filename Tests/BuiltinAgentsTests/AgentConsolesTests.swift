import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A session of the workspace, known to the app.
@MainActor private func session(_ rig: AppRig, _ p: SessionCreate) async throws -> Session {
    let s = try #require(await rig.app.call(p))
    rig.app.upsert(s)
    return s
}

extension OneAtATime {
    /// What someone else starts gets a tab behind the one you're looking at: it neither covers it nor takes the pane.
    @Test func aSessionStartedElsewhereTakesNothing() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        let mine = try await session(rig, SessionCreate(worktreeId: rig.workspace.id, command: "sleep 30"))
        area.open(TabURI.session(mine.id))
        let other = try await session(rig, SessionCreate(worktreeId: rig.workspace.id, command: "sleep 31"))
        area.reconcile()
        #expect(area.layout.tab(uri: TabURI.session(other.id)) != nil)
        #expect(area.layout.focusedGroup?.selectedTab?.uri == TabURI.session(mine.id))
    }

    /// A click on an agent starts it on the screen you are on; with ⌘ held it starts in a new group of the same project
    /// (the button at the end of the tabs, "+" and the empty screen all go through this).
    @Test func anAgentStartedWithCommandHeldGetsAGroupOfItsOwn() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id), here = rig.workspace.id
        rig.app.connected = true   // the rig hands the app its daemon without the launch that says so
        area.startAgent(Session.shellAgent, elsewhere: true)
        #expect(try await waitFor(15) { rig.app.sessions.contains { rig.app.worktree($0.worktreeId) != nil } })   // a worktree
        let made = try #require(rig.app.sessions.first)
        #expect(made.worktreeId != here && rig.app.worktree(made.worktreeId)?.repoId == rig.project.id)
        area.startAgent(Session.shellAgent, elsewhere: false)
        #expect(try await waitFor { rig.app.sessions.contains { $0.worktreeId == here } })
        #expect(rig.app.sessions.count == 2)
    }

    /// `kelp open` beside you: the pane appears, and the one you're in stays the focused one.
    @Test func openingBesideYouLeavesYourPaneFocused() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        area.arrangedByHand()
        let mine = try await session(rig, SessionCreate(worktreeId: rig.workspace.id, command: "sleep 30"))
        area.open(TabURI.session(mine.id))
        let other = try await session(rig, SessionCreate(worktreeId: rig.workspace.id, command: "sleep 31"))
        area.showAside(TabURI.session(other.id), split: .down)
        #expect(area.layout.root?.sessions.count == 2)
        #expect(area.layout.focusedGroup?.selectedTab?.uri == TabURI.session(mine.id))
    }

    /// A project of this Mac offers Run in Dev Container, checked while it does.
    @Test func aProjectOffersToRunInItsDevContainer() {
        let rig = BareApp()
        func item() -> NSMenuItem? {
            let menu = NSMenu()
            WorkspaceActions(rig.app).addDevContainer(to: menu, rig.project)
            return menu.items.first { $0.title == "Run in Dev Container" }
        }
        #expect(item()?.state == .off)
        rig.app.uiState[Repo.devContainerKey] = .array([.string(rig.project.id)])
        #expect(item()?.state == .on)
    }

    /// A chat offers Continue On for the copies of its project, by where they are; a project with none offers nothing.
    @Test func aChatOffersItsProjectsCopiesToMoveTo() async throws {
        let rig = BareApp()
        let chat = Session(worktreeId: rig.workspace.id, cwd: rig.workspace.path, command: "claude", agent: "claude")
        rig.app.sessions = [chat]
        func moves() -> [String]? {
            let menu = NSMenu()
            AgentActions(rig.app).addMove(to: menu, chat.id)
            return menu.items.first { $0.title == "Continue On" }?.submenu?.items.map(\.title)
        }
        #expect(moves() == nil)
        rig.app.repos.append(
            Repo(name: rig.project.name, path: "/tmp/elsewhere/" + rig.project.name, baseBranch: "main"))
        #expect(moves() == ["This Mac"])
    }

    /// Follow Edits: an edited file shows in a pane beside the agent, which stays in front and focused; the next file
    /// takes that tab, one the user edited meanwhile stays.
    @Test func followedEditsShowBesideTheAgentInOneTab() async throws {
        let rig = try await AppRig(files: ["a.txt": "a\n", "b.txt": "b\n", "c.txt": "c\n"])
        defer { rig.done() }
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        area.arrangedByHand()
        let mine = try await session(rig, SessionCreate(worktreeId: rig.workspace.id, command: "sleep 30"))
        let agent = TabURI.session(mine.id)
        area.open(agent)
        let a = TabURI.file(rig.workspace.path + "/a.txt"), b = TabURI.file(rig.workspace.path + "/b.txt")
        area.showBeside(a, of: agent, replacing: nil)
        #expect(area.layout.root?.sessions.count == 2)
        #expect(area.layout.focusedGroup?.selectedTab?.uri == agent)
        #expect(
            area.layout.group(of: area.layout.tab(uri: a)?.id ?? "")
                != area.layout.group(of: area.layout.tab(uri: agent)?.id ?? ""))
        area.showBeside(b, of: agent, replacing: a)
        #expect(area.layout.tab(uri: a) == nil && area.layout.tab(uri: b) != nil)
        #expect(area.layout.root?.sessions.count == 2 && area.layout.focusedGroup?.selectedTab?.uri == agent)
    }
}

extension OneAtATime {
    /// An agent's command lives on the agent's line: no tab, no sidebar row, not an agent among agents. The agent gone, a
    /// command still running gets a tab; moved to a tab, it stays there.
    @Test func aCommandBelongsToItsAgentWhileItLives() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let wid = rig.workspace.id, app = rig.app
        var agent = Session(worktreeId: wid, cwd: "/", command: "claude", agent: "claude")
        var run = Session(worktreeId: wid, cwd: "/", command: "swift build", agent: "custom", title: "swift build")
        run.startedBy = agent.id
        app.sessions = [agent, run]
        let area = EditorArea(app: app, workspaceId: wid)
        area.reconcile()
        #expect(area.layout.tab(uri: TabURI.session(agent.id)) != nil)
        #expect(area.layout.tab(uri: TabURI.session(run.id)) == nil)
        #expect(app.workbench.shownSessions.map(\.id) == [agent.id])
        #expect(!run.isChat && agent.isChat)

        agent.status = .exited
        app.sessions = [agent, run]
        area.reconcile()
        #expect(area.layout.tab(uri: TabURI.session(run.id)) != nil)

        agent.status = .idle
        app.sessions = [agent, run]
        app.workbench.openInTab(run.id)
        #expect(!app.workbench.isOnLine(run))
    }
}

/// The bar under a terminal fills while an agent typed into it runs, and goes with that agent.
@MainActor @Test func anAgentTypedIntoATerminalGetsItsBar() async throws {
    _ = testHome
    let app = AppModel(builtins: [])
    var terminal = Session(id: "t", worktreeId: "w", cwd: "/", command: "/bin/zsh", agent: Session.shellAgent)
    var run = Session(id: "r", worktreeId: "w", cwd: "/", command: "swift build")
    (run.status, run.startedBy) = (.working, "t")
    app.sessions = [terminal, run]
    let bar = CommandsBar(session: "t", app: app)
    #expect(bar.isHidden)
    for (agent, hidden) in [(Session.claudeAgent, false), (Session.shellAgent, true), (Session.claudeAgent, false)] {
        terminal.agent = agent
        app.sessions = [terminal, run]
        #expect(try await waitFor(5) { bar.isHidden == hidden }, "\(agent)")
    }
}

/// The clocks that move times on (a running command's on the agent's bar, the sidebar's rows) end with what they're
/// for, not tick on for nobody.
@MainActor @Test func aClockEndsWithItsView() {
    _ = testHome
    let app = AppModel(builtins: [])
    weak var sidebarClock: Timer?, barClock: Timer?
    autoreleasepool {
        let sidebar = SidebarController(app: app)
        _ = sidebar.view
        sidebarClock = sidebar.clock
        let bar = CommandsBar(session: "s", app: app)
        bar.commands = [AgentCommand(id: "c", command: "swift build")]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered,
            defer: true)   // never shown
        window.isReleasedWhenClosed = false
        window.contentView = bar   // released with the window, never taken out of it
        barClock = bar.clock
        #expect(sidebar.clock?.isValid == true && bar.clock?.isValid == true)
    }
    #expect(sidebarClock?.isValid != true && barClock?.isValid != true)
}

/// What a command last printed: the last line with anything on it, a progress line's latest state.
@MainActor @Test func aRunsLastLineIsWhatItPrintedLast() {
    #expect(CommandsBar.lastLine("Compiling\n[1/5] a\r[2/5] b\r\n\n") == "[2/5] b")
    #expect(CommandsBar.lastLine("  \n") == nil)
}

/// A shell command sent to the background runs, by its mark and its time, until it ends with the code its notice gives.
@MainActor
@Test(
    arguments: [
        (nil, AgentStatus.working, "1m"), (.background, .working, "1m"), (.ok, .done, "10s"), (.failed, .error, "10s"),
        (.stopped, .exited, "10s")
    ] as [(AgentCommand.Outcome?, AgentStatus, String)])
func aShellCommandRunsUntilItEnds(outcome: AgentCommand.Outcome?, mark: AgentStatus, time: String) {
    let start = Date(timeIntervalSince1970: 0), now = start.addingTimeInterval(60)
    let command = AgentCommand(
        id: "t", command: "npm test", started: start, ended: start.addingTimeInterval(10), outcome: outcome)
    #expect(CommandRow.status(command) == mark && CommandRow.time(command, now: now) == time)
}

/// A command's end, by its exit code.
@MainActor @Test func aRunEndsFineStoppedOrFailed() {
    #expect(CommandRow.status(exit: 0) == .done)
    #expect(CommandRow.status(exit: 143) == .exited)
    #expect(CommandRow.status(exit: 1) == .error && CommandRow.status(exit: nil) == .error)
}

/// `session(_:)` answers from an index made after each change of `sessions`: a record replaced, added or removed is
/// what the next lookup finds, never the one before it.
@MainActor @Test func aSessionLookupFollowsEveryChange() {
    let m = AppModel(builtins: [])
    var a = Session(id: "a", cwd: "/", command: "x"), b = Session(id: "b", cwd: "/", command: "y")
    m.sessions = [a, b]
    #expect(m.session("b")?.command == "y" && m.session("zz") == nil)
    a.title = "renamed"
    m.sessions[0] = a
    #expect(m.session("a")?.title == "renamed")
    m.sessions.remove(at: 0)
    #expect(m.session("a") == nil && m.session("b")?.command == "y")
    b.command = "z"
    m.sessions.append(Session(id: "c", cwd: "/", command: "c"))
    m.upsert(b)
    #expect(m.session("b")?.command == "z" && m.session("c")?.command == "c")
}
