import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The panes of a server's chats while its connection is down: they stand still until the server is known not to answer,
// are one until it does, and then stand as before. What a terminal does to reach it moves nothing.

/// A window with chats of "devbox" side by side, and what kelpd and the server say there: a chat that a terminal
/// attaches to is awake at once, and while the server is away its connection drops again a moment later.
@MainActor private final class Devbox {
    let rig: HalvesRig, area: EditorArea, chats: [String]
    /// The panes at first, by what their tabs show.
    let stood: [[String]]
    var isAway = false, wantsPassword = false
    /// The server answers, but a terminal that attaches ends at once and wakes nothing.
    var endsAtOnce = false
    /// The server is back once this many tries have failed.
    var failing = Int.max
    /// How often the panes came to stand otherwise, and how often a terminal attached in vain.
    private(set) var moves = 0, vain = 0
    /// The widths the panes had side by side: one set of them if nothing moved the dividers.
    private(set) var widths: Set<[CGFloat]> = []
    private var attached: [String: Date] = [:], drops: [String: Date] = [:]
    var app: AppModel { rig.app }
    var panes: [[String]] { Self.panes(area.layout) }
    var allBack: Bool { panes == stood && chats.allSatisfy { app.session($0)?.status == .idle } }

    private static func panes(_ layout: WorkspaceLayout) -> [[String]] {
        (layout.root?.sessions ?? []).map { layout.groups[$0]?.tabs.map(\.uri) ?? [] }
    }

    /// `lost`: the connection dropped before the window was there.
    init(chats count: Int, file: Bool = false, lost: Bool = false) async throws {
        rig = try HalvesRig(project: false)
        chats = (0..<count).map { "devbox\($0)" }
        let app = rig.app, folder = Paths.root.appendingPathComponent("remote/devbox/stands").path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(RemoteHost(host: "devbox", path: "/srv/app")).write(
            to: URL(fileURLWithPath: folder + "/" + RemoteHost.marker))
        let heal = HostHeal.of(app)
        (heal.spacing, heal.pauses) = (0.02, [0.1])
        app.connected = true
        app.repos = [Repo(id: "rh", name: "Atlas", path: folder)]
        app.worktrees = [Worktree(id: "wh", repoId: "rh", branch: "main", path: folder)]
        app.sessions = chats.map {
            var chat = Session(id: $0, worktreeId: "wh", cwd: folder, command: "claude", agent: "claude", status: .idle)
            (chat.tmux, chat.title, chat.titleManual) = ("kelp-" + $0, $0, true)
            chat.pid = 1   // its agent has run: one without is opened only to be read, and doesn't wake as it is chosen
            if lost { (chat.status, chat.exitCode) = (.exited, 255) }
            return chat
        }
        var layout = WorkspaceLayout()
        let tabs = chats.map { layout.add(TabURI.session($0)).id }
        if file {
            let path = NSTemporaryDirectory() + "devbox-plan.txt"
            try "plan".write(toFile: path, atomically: true, encoding: .utf8)
            layout.add(TabURI.file(path), select: false)
        }
        layout.tile(tabs)
        stood = Self.panes(layout)
        app.workbench.layouts["wh"] = layout
        app.workbench.show(workspace: "wh")
        area = try #require(rig.main.editors.current)
        heal.ask = { [weak self] host in self?.answer(host) }
        track(owner: self, now: false) {
            app.workbench.layouts["wh"].root
        } changed: { [weak self] _ in
            self?.moves += 1
        }
        // The panes beside the focused one get their terminals one turn of the run loop at a time. Each has attached
        // before the first drop, or a slow Mac's first attach would count as one in vain.
        try await live { chats.allSatisfy { attached[$0] != nil } }
    }

    private func answer(_ host: String) -> HostStats {
        let answers = !isAway && !wantsPassword
        failing -= answers ? 0 : 1
        if failing == 0 { isAway = false }
        let words = "ssh: connect to host devbox port 22: Operation timed out"
        return HostStats(host: host, connected: answers, error: answers ? nil : words)
    }

    func say(_ id: String, _ status: AgentStatus) {
        guard var chat = app.session(id) else { return }
        (chat.status, chat.exitCode) = (status, status == .exited ? 255 : nil)   // ssh's: the connection dropped
        app.upsert(chat)
    }

    func drop() {
        isAway = true
        chats.forEach { say($0, .exited) }
    }

    func pane(_ chat: String) -> PaneView? { SessionTab.of(chat, in: app)?.pane }

    /// Lives on until `done`, and then for a while more.
    func live(at place: SourceLocation = #_sourceLocation, until done: () -> Bool = { true }) async throws {
        try await waitFor(4, sourceLocation: place) {
            step()
            return done()
        }
        let end = Date() + 0.2
        try await waitFor {
            step()
            return Date() >= end
        }
    }
    private func step() {
        for id in chats {
            if let pane = pane(id), pane.attached, pane.attachedAt != attached[id] {
                attached[id] = pane.attachedAt
                if endsAtOnce { continue }
                if isAway { (vain, drops[id]) = (vain + 1, Date() + 0.02) }
                say(id, .idle)
            } else if let at = drops[id], Date() >= at {
                drops[id] = nil
                say(id, .exited)
            }
        }
        rig.lay()
        let shown = area.layout.root?.sessions ?? []
        if shown.count == stood.count { widths.insert(shown.compactMap { area.groupViews[$0]?.frame.width }) }
    }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PanesOfAServer {
        /// However long the server is away, the panes become one once and are back once, also when it goes again.
        @Test(arguments: [(1, true), (2, false), (2, true), (3, false)])
        func theyAreOneWhileItIsAwayAndThenStandAsBefore(chats: Int, file: Bool) async throws {
            let devbox = try await Devbox(chats: chats, file: file)
            defer { devbox.rig.end() }
            #expect(devbox.moves == 0 && devbox.panes == devbox.stood)
            for time in 0..<2 {
                devbox.drop()
                try await devbox.live { devbox.panes.count == 1 }
                #expect(devbox.moves == 2 * time + 1 && devbox.panes == [devbox.stood.flatMap(\.self)])
                devbox.isAway = false
                try await devbox.live { devbox.allBack }
                #expect(devbox.moves == 2 * time + 2 && devbox.allBack)
            }
            #expect(devbox.vain == 0 && devbox.widths.count == 1)
        }

        /// A drop that is over by the second try moves nothing, and no more does one from before Kelp opened.
        @Test(arguments: [false, true]) func aShortDropMovesNothing(before: Bool) async throws {
            let devbox = try await Devbox(chats: 1, file: true, lost: before)
            defer { devbox.rig.end() }
            if !before {
                devbox.failing = 1
                devbox.drop()
            }
            try await devbox.live { devbox.allBack }
            #expect(devbox.moves == 0 && devbox.allBack)
        }

        /// A chat chosen while its server is away waits for it, one whose terminal is made only now as well.
        @Test(arguments: [false, true]) func aChatChosenMeanwhileWaitsForTheServer(new: Bool) async throws {
            let devbox = try await Devbox(chats: 2)
            defer { devbox.rig.end() }
            devbox.drop()
            try await devbox.live { devbox.panes.count == 1 }
            let front = devbox.area.layout.focusedGroup?.selectedTab
            let other = try #require(devbox.area.layout.allTabs.first { $0 != front })
            if new { devbox.area.contents[other.id] = nil }
            devbox.app.workbench.open(other.uri)
            try await devbox.live()
            #expect(devbox.pane(TabURI.body(other.uri))?.attached == false)
            #expect(devbox.moves == 1 && devbox.vain == 0)
            devbox.isAway = false
            try await devbox.live { devbox.allBack }
            #expect(devbox.moves == 2 && devbox.allBack)
        }

        /// A paused chat wakes as it is chosen, as ever. The others are out of sight then, so its terminal is the one
        /// that asks whether the server is back.
        @Test func aChatThatWakesBringsTheOthersBack() async throws {
            let devbox = try await Devbox(chats: 2)
            defer { devbox.rig.end() }
            devbox.drop()
            try await devbox.live { devbox.panes.count == 1 }
            HostHeal.of(devbox.app).pauses = [60]
            try await devbox.live()
            let front = devbox.area.layout.focusedGroup?.selectedTab
            let other = try #require(devbox.area.layout.allTabs.first { $0 != front })
            devbox.say(TabURI.body(other.uri), .paused)
            devbox.isAway = false
            devbox.app.workbench.open(other.uri)
            try await devbox.live { devbox.allBack }
            #expect(devbox.moves == 2 && devbox.allBack)
        }

        /// Reconnect attaches without asking first, which a server that wants a password needs. The panes are back with
        /// it, and one again if it was in vain.
        @Test(arguments: [(true, 2), (false, 3)]) func reconnectByHandBringsThemBack(password: Bool, moves: Int)
            async throws
        {
            let devbox = try await Devbox(chats: 2)
            defer { devbox.rig.end() }
            devbox.wantsPassword = password
            devbox.drop()
            try await devbox.live { devbox.panes.count == 1 }
            devbox.isAway = !password
            let front = try #require(devbox.area.layout.focusedGroup?.selectedTab)
            let bar = try #require(devbox.pane(TabURI.body(front.uri))?.restartButton)
            try await devbox.live { !bar.isHidden }
            click(bar)
            try await devbox.live { devbox.moves == moves }
            #expect(devbox.moves == moves && devbox.allBack == password)
        }

        /// The chat's field goes with the connection. The one that comes back with it has the keyboard, with the caret
        /// where it was, unless the user went elsewhere meanwhile or was elsewhere all along.
        @Test(arguments: [(true, false, "Go! on"), (true, true, "Go on"), (false, false, "Go on")])
        func theFieldHasTheKeyboardAgainWithTheServer(typesHere: Bool, leaves: Bool, says: String) async throws {
            let devbox = try await Devbox(chats: 1, file: true)
            defer { devbox.rig.end() }
            let pane = try #require(devbox.pane("devbox0")), window = devbox.rig.window, elsewhere = NSTextView()
            window.contentView?.addSubview(elsewhere)
            pane.showChat(true)
            let field = { pane.allSubviews(of: StartPrompt.self).first }
            try await devbox.live { field()?.window != nil }
            let first = try #require(field())
            first.value = "Go on"
            pane.focus()
            first.caret = 2
            if !typesHere { window.makeFirstResponder(elsewhere) }
            HostHeal.of(devbox.app).pauses = [60]   // the server isn't back before the user went
            devbox.drop()
            try await devbox.live { field() == nil }
            if leaves { window.makeFirstResponder(elsewhere) }
            devbox.isAway = false
            HostHeal.of(devbox.app).happened(.network)
            try await devbox.live { devbox.allBack && field()?.window != nil }
            #expect(field() !== first)
            (window.firstResponder as? NSTextView)?.insertText(
                "!", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(pane.chat?.model.draft.text == says)
            #expect(elsewhere.string == (says == "Go on" ? "!" : ""))
        }

        /// A terminal that attaches and ends at once is a try that failed: the bar offers Reconnect until the next one,
        /// and one that holds brings the chat back.
        @Test func anAttachThatEndsAtOnceIsATryThatFailed() async throws {
            let devbox = try await Devbox(chats: 1)
            defer { devbox.rig.end() }
            let heal = HostHeal.of(devbox.app), pane = try #require(devbox.pane("devbox0"))
            (heal.patience, heal.pauses) = (0.1, [60])
            (devbox.endsAtOnce, devbox.failing) = (true, 1)
            let first = pane.attachedAt
            devbox.drop()
            devbox.isAway = false
            try await devbox.live { pane.attachedAt != first && !pane.attached }
            #expect(!pane.restartButton.isHidden && pane.restartButton.title == "Reconnect")
            #expect(pane.lostWords(devbox.app.session("devbox0")).hasPrefix("Connection lost. Trying again in "))
            devbox.endsAtOnce = false
            click(pane.restartButton)
            try await devbox.live { devbox.allBack }
            #expect(devbox.allBack && pane.attached)
        }
    }
}
