import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Agents
@testable import Daemon
@testable import DaemonTestKit

// Changing the model, effort and mode of an OpenCode or Kilo chat, through Kelp's plugin in it.

/// OpenCode 2 or Kilo with that plugin, as far as kelpd sees it: it says what there is to pick, draws under its prompt
/// what it runs with, and with each pick it takes the next line of `SHOWS`, `LATE` seconds after its start at the
/// earliest. What it was handed goes to a `took` file.
private let standIn = #"""
    [[ "$*" == *--version* ]] && { echo opencode v2.6.7; exit }
    draw() { print -n -- $'\e[H\e[J\r\n  ┃  a message\r\n  ┃  '$1$'\r\n  ╹▀▀▀▀▀▀\r\n' }
    print -r -- '{"models":[{"id":"x/alpha","name":"Alpha","provider":"X","efforts":["low","high"]},
      {"id":"x/beta","name":"Beta","provider":"X","efforts":[]}],"modes":["manual","plan"]}' > $KELP_TUNING.offers
    shows=("${(@s:|:)SHOWS}"); draw ${BEFORE:-Build · Alpha X · high}
    while sleep 0.02; do
      [[ -n $shows[1] && -s $KELP_TUNING.choice && $SECONDS -ge ${LATE:-0} ]] || continue
      cat $KELP_TUNING.choice >> $KELP_TUNING.took; echo >> $KELP_TUNING.took
      draw $shows[1]; shift shows; sleep 0.2; : > $KELP_TUNING.choice   # kelpd has read the screen by then
    done
    """#

private func plugged(_ agent: String, shows: [String] = [], before: String = "") async throws -> (
    ls: LiveSession, files: TuningFiles, took: () throws -> [PluginTuning.Pick]
) {
    let folder = tmp(), script = folder.appendingPathComponent("agent.zsh")
    try standIn.write(to: script, atomically: true, encoding: .utf8)
    let session = Session(cwd: folder.path, command: agent, agent: agent)
    let tuning = folder.appendingPathComponent(session.id)
    let ls = try LiveSession(
        record: session, manifest: AgentManifest(id: agent, name: agent, command: "/bin/zsh"),
        argv: ["/bin/zsh", "-f", script.path],
        env: [
            "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "SHOWS": shows.joined(separator: "|"), "BEFORE": before,
            PluginTuning.variable: tuning.path
        ], historyDir: folder, cols: 80, rows: 24, callbacks: .init())
    ls.start()
    let files = try #require(TuningFiles(session, in: folder))
    #expect(try await waitFor(15) { try files.offers != nil && Screen.text(of: ls).contains("╹▀") })
    ls.state.withLock { $0.startedUp = true }
    return (ls, files, { try taken(session.id, in: folder) })
}

private func taken(_ id: String, in folder: URL) throws -> [PluginTuning.Pick] {
    try String(contentsOf: folder.appendingPathComponent("\(id).took"), encoding: .utf8).split(separator: "\n").map {
        try JSONDecoder().decode(PluginTuning.Pick.self, from: Data($0.utf8))
    }
}

/// The same OpenCode in a chat of kelpd's.
private func openCode(_ settings: String) async throws -> (
    w: (d: Daemon, c: RPCClient, root: URL), agent: AgentManifest, id: String
) {
    let folder = tmp(), script = folder.appendingPathComponent("opencode")
    try "#!/bin/zsh -f\n\(settings)\n\(standIn)".write(to: script, atomically: true, encoding: .utf8)
    chmod(script.path, 0o755)
    var agent = try #require(AgentManifest.presets.first { $0.id == "opencode" })
    agent.command = script.path
    let w = try daemon(agents: [agent])
    return (w, agent, try await w.c.call(SessionCreate(cwd: folder.path, agent: "opencode")).id)
}

extension Screen {
    fileprivate static func text(of ls: LiveSession) throws -> String {
        try text(of: ls.state.withLock { $0.drawn }, cols: 80, rows: 24)
    }
}

@Suite struct PluginTuneTests {
    /// OpenCode takes a pick at once, and it counts as taken when its screen shows it, or can't be read. A choice made
    /// in its terminal and not sent yet may stand in the way, which only shows then: it gets the pick a second time.
    /// One it doesn't take is taken back, so that it doesn't come later by itself.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [
            (["Build · Beta X"], SessionTune(id: "", model: "x/beta", effort: "default"), 1, true),
            (["Build · Alpha X · high", "Plan · Alpha X · high"], SessionTune(id: "", mode: .plan), 2, true),
            (["Build · Alpha X · high", "Build · Alpha X · high"], SessionTune(id: "", mode: .plan), 2, false),
            (["Pick a theme"], SessionTune(id: "", effort: "low"), 1, true),
            ([], SessionTune(id: "", mode: .plan), 0, false)
        ] as [([String], SessionTune, Int, Bool)])
    func openCodeTakesAPickAtOnce(shows: [String], change: SessionTune, tries: Int, isTaken: Bool) async throws {
        let (ls, files, took) = try await plugged("opencode", shows: shows)
        defer { _ = ls.discard() }
        #expect(try await ls.pick(change, files, in: "ses_1") == isTaken)
        #expect(files.pick == nil)
        let picks = tries == 0 ? [] : try took()
        #expect(
            picks.map(\.over)
                == Array(
                    repeating: .init(model: "x/alpha", effort: "high", mode: .manual, agent: "Build"), count: tries))
        #expect(
            picks.allSatisfy {
                $0.session == "ses_1" && $0.choice.mode == change.mode && $0.choice.model == change.model
            })
        let setup = try #require(ls.setup(files, nil, said: .distantPast)), to = isTaken ? change : SessionTune(id: "")
        #expect(setup.takes == true && setup.next == nil)
        #expect(setup.model == (to.model == nil ? "Alpha" : "Beta") && setup.mode == to.mode ?? .manual)
        #expect(setup.effort == (to.model == nil ? to.effort ?? "high" : nil))
    }

    /// Kilo takes it with its next message, and what was picked before that comes along. What was changed in its terminal
    /// since goes first.
    @Test(.timeLimit(minutes: 1)) func kiloTakesAPickWithItsNextMessage() async throws {
        let (ls, files, _) = try await plugged("kilo", before: "Code  · Alpha X")
        defer { _ = ls.discard() }
        #expect(try await ls.pick(SessionTune(id: "", model: "x/beta"), files, in: "ses_1"))
        #expect(try await ls.pick(SessionTune(id: "", mode: .plan), files, in: "ses_1"))
        var setup = try #require(ls.setup(files, nil, said: .distantPast))
        #expect(setup.model == "Alpha" && setup.mode == .manual)
        #expect(setup.next?.model == "Beta" && setup.next?.mode == .plan)
        ls.state.withLock {
            $0.ring = Data("  ┃  Plan  · Alpha X\r\n  ╹▀▀▀".utf8)
            $0.logSize += 1
        }
        setup = try #require(ls.setup(files, nil, said: Date()))
        #expect(setup.mode == .plan && setup.next?.model == "Beta" && setup.next?.mode == nil)
    }

    /// The screen is newer than the record, unless a message came since it was read. Then it is read again.
    @Test(.timeLimit(minutes: 1)) func whatTheScreenSaidStandsTillAMessageComes() async throws {
        let (ls, files, _) = try await plugged("opencode", before: "My Reviewer · Alpha X")
        defer { _ = ls.discard() }
        let read = ChatSetup(model: "beta", mode: .plan)
        let shown = try #require(ls.setup(files, read, said: .distantPast))
        #expect(shown.model == "Alpha" && shown.mode == nil && shown.modeName == "My Reviewer")
        ls.state.withLock {
            $0.ring = Data("Pick a theme".utf8)
            $0.logSize += 1
        }
        #expect(ls.setup(files, read, said: .distantPast) == shown)
        let since = try #require(ls.setup(files, read, said: Date() + 1))
        #expect(since.model == "Beta" && since.mode == .plan && since.modeName == nil)
        // A message makes it look again, also long after the last key or pick.
        let offers = ls.logURL.deletingPathExtension().appendingPathExtension("offers")
        try FileManager.default.setAttributes([.modificationDate: Date() - 9], ofItemAtPath: offers.path)
        ls.state.withLock { $0.ring = Data("  ┃  Build  · Alpha X\r\n  ╹▀▀▀".utf8) }
        let next = try #require(ls.setup(files, read, said: Date()))
        #expect(next.model == "Alpha" && next.mode == .manual)
    }

    /// Kelp's files are named to an agent that reads them, and to no other. The window hears of each change, a chat that
    /// sleeps takes a pick as it wakes, and the files go with the chat.
    @Test(.timeLimit(minutes: 2)) func aChatsMenusComeFromItsAgent() async throws {
        let (w, agent, id) = try await openCode("SHOWS='Plan · Beta X|Build · Beta X'")
        defer { w.d.stop() }
        func runs() async throws -> [String?] {
            let setup = try await w.c.call(SessionConversation(id: id))?.setup
            return [setup?.model, setup?.effort, setup?.mode?.rawValue]
        }
        #expect(
            try await waitFor(30) {
                guard w.d.sessions.existing(id)?.startedUp == true else { return false }
                return try await runs() == ["Alpha", "high", "manual"]
            })
        let offers = try await w.c.call(SessionOffers(id: id))
        #expect(offers.models.map(\.name) == ["Alpha", "Beta"] && offers.modes == [.manual, .plan])
        let heard = OSAllocatedUnfairLock<String?>(initialState: nil)
        w.c.onNotification = { method, params in
            guard method == ConversationEvent.name, let event = try? params.decode(ConversationEvent.self) else {
                return
            }
            heard.withLock { $0 = event.version }
        }
        w.c.notify(WatchStart(.conversation, id))
        #expect(try await waitFor(10) { heard.withLock(\.self) != nil })
        let before = heard.withLock(\.self)
        #expect(try await w.c.call(SessionTune(id: id, model: "x/beta", effort: "default", mode: .plan)))
        #expect(try await runs() == ["Beta", nil, "plan"])
        #expect(try await waitFor(10) { heard.withLock(\.self) != before })

        _ = w.d.sessions.pause(try #require(w.d.sessions.live.remove(id)), [agent])
        #expect(try await waitFor(10) { try w.d.store.session(id)?.status == .paused })
        #expect(try await w.c.call(SessionTune(id: id, mode: .manual)))
        let history = w.root.appendingPathComponent("history")
        let slept = try #require(try w.d.store.session(id)), files = try #require(TuningFiles(slept, in: history))
        #expect(files.pick?.choice.mode == .manual && files.offers != nil)
        w.d.sessions.discard(slept)
        #expect(files.pick == nil && files.offers == nil)
    }

    /// A chat taken back to before its first message starts anew, with what it ran with. Its next message waits until
    /// OpenCode took that, however long it takes.
    @Test(.timeLimit(minutes: 2)) func aChatTakenBackRunsWithWhatItRanWith() async throws {
        let (w, _, id) = try await openCode("SHOWS='Plan · Beta X'; LATE=5")
        defer { w.d.stop() }
        let history = w.root.appendingPathComponent("history"), live = w.d.sessions
        #expect(try await waitFor(30) { live.existing(id)?.startedUp == true })
        let ls = try #require(live.existing(id)), files = try #require(TuningFiles(ls.snapshot, in: history))
        ls.transcriptPath = "ses_1"
        #expect(try await w.c.call(SessionTune(id: id, model: "x/beta", effort: "default", mode: .plan)))
        #expect(try await w.c.call(SessionGoBack(id: id, after: nil, answers: 1, files: 0)))
        #expect(files.pick == nil)
        let picks = try taken(id, in: history)
        #expect(picks.map(\.session) == ["ses_1", nil] && picks.last?.over == nil)
        #expect(picks.last?.choice.model == "x/beta" && picks.last?.choice.mode == .plan)
        _ = try await w.c.call(SessionKill(id: id))
    }

    @Test(arguments: [
        ("opencode", "opencode v2.6.7", true), ("opencode", "1.17.11", false), ("kilo", "7.11.3", true),
        ("pi", "0.9", false)
    ])
    func onlyAnAgentThatReadsThemHearsOfTheFiles(id: String, version: String, hears: Bool) throws {
        let w = try daemon(), command = tmp().appendingPathComponent(id).path
        defer { w.d.stop() }
        try "#!/bin/sh\necho '\(version)'\n".write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        let agent = try #require(AgentManifest.presets.first { $0.id == id })
        let session = Session(id: "s", cwd: w.root.path, command: command, agent: id, argv: [command])
        let named = w.d.sessions.setup.launchEnv(agent, session)[PluginTuning.variable]
        #expect(named == (hears ? w.root.appendingPathComponent("history/s").path : nil))
    }
}
