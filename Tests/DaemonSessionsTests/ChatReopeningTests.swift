import Agents
import Core
import CoreEvents
import Foundation
import TestSupport
import Testing
import os

@testable import AgentData
@testable import Daemon
@testable import DaemonTestKit

// Changing a chat's model, effort or mode for an agent that takes them only as it starts (`ChatReopening.tune`).

/// A chat with an agent that notes what it is started with and each line it gets. Started with "broken", it ends, and
/// with "late" once it got a line. Asked for its models, it waits for the file `answers`.
private struct Chat {
    static let name = "0d6fd9b5-2f0c-4a53-9f05-3c1f0b8f5c11"
    let d: Daemon, c: RPCClient, root: URL, id: String, file: URL, answers: String
    private let notes: String

    init(
        _ agent: String = "qwen", file: URL = URL(fileURLWithPath: "/chats/\(name).jsonl"), in folder: URL = tmp()
    ) async throws {
        let command = tmp().appendingPathComponent(agent).path, notes = command + ".notes"
        answers = command + ".answers"
        let script = """
            #!/bin/sh
            echo "start $*" >> '\(notes)'
            case "$*" in
              *broken*) echo 'no such model'; exit 1 ;;
              *late*) read -r line; echo 'no such model'; exit 1 ;;
              debug*) while [ ! -e '\(answers)' ]; do sleep 0.05; done; echo '{}'; exit ;;
              *asks*) echo 'Do you trust this folder?'; read -r line; clear ;;
              *) echo ready ;;   # its first screen
            esac
            while read -r line; do echo "$line" >> '\(notes)'; done
            """
        try script.write(toFile: command, atomically: true, encoding: .utf8)
        chmod(command, 0o755)
        (d, c, root) = try daemon(agents: [
            AgentManifest(
                id: agent, name: agent, command: command, modelFlag: "--model", resumeArgs: ["--continue"],
                resumeIdFlag: "--resume")
        ])
        id = try await c.call(SessionCreate(cwd: folder.path, agent: agent)).id
        (self.file, self.notes) = (file, notes)
        let (d, id) = (d, id)
        #expect(try await waitFor(20) { d.sessions.existing(id)?.startedUp == true })
    }

    var session: Session? { d.sessions.existing(id)?.snapshot }
    func noted() throws -> [String] {
        try String(contentsOfFile: notes, encoding: .utf8).split(separator: "\n").map(String.init)
    }
    /// What the agent's hooks say, in the conversation it's in.
    func turn(_ events: String..., by client: RPCClient? = nil) async throws {
        for event in events {
            _ = try await (client ?? c).call(SessionHook(id: id, event: event, transcript: file.path))
        }
    }
    /// Begins a change of the model, and returns once an agent started with it.
    func tuning(_ model: String) async throws -> Task<Bool, Error> {
        let pid = session?.pid, change = SessionTune(id: id, model: model)
        let changed = Task { [c] in try await c.call(change) }
        #expect(try await waitFor(20) { session.map { $0.pid != pid } == true })
        return changed
    }
}

@Suite struct ChatReopeningTests {
    /// The agent is opened again in its own conversation, under the same id, and comes back as it was when it won't
    /// start with the change. A message sent meanwhile reaches the new one.
    @Test(.timeLimit(minutes: 2)) func aChatIsOpenedAgainWithTheChange() async throws {
        let chat = try await Chat(), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        #expect(try await c.call(SessionTune(id: id, model: "a")))   // nothing was said: it starts over
        #expect(try chat.noted() == ["start ", "start --model a"])
        let new = try await c.call(SessionConversation(id: id))
        #expect(new?.turns.isEmpty == true && new?.setup?.model == "a")
        try await chat.turn("working", "done")
        _ = try await c.call(SessionMarkRead(id: id))
        #expect(try await c.call(SessionTune(id: id, model: "b")))
        #expect(try chat.noted().last == "start --model b --resume \(Chat.name)")
        #expect(try await c.call(SessionConversation(id: id)) == nil)   // its file isn't there, and it isn't new
        #expect(chat.session?.status == .done && chat.session?.unread == false)
        #expect(chat.d.sessions.existing(id)?.transcriptPath == chat.file.path)

        let pid = chat.session?.pid
        async let changed = c.call(SessionTune(id: id, model: "c"))
        #expect(try await waitFor(20) { chat.session.map { $0.pid != pid } == true })
        _ = try await c.call(SessionSend(id: id, text: "go on", enter: true))
        #expect(try await changed)
        #expect(
            try await waitFor(20) { try chat.noted().suffix(2) == ["start --model c --resume \(Chat.name)", "go on"] })

        try await chat.turn("done")
        let refused = await #expect(throws: RPCError.self) { try await c.call(SessionTune(id: id, model: "broken")) }
        #expect(refused?.isNotStarted == true && refused?.message == "no such model")
        #expect(try await waitFor(20) { chat.d.sessions.existing(id)?.startedUp == true })
        #expect(try chat.noted().suffix(2) == ["broken", "c"].map { "start --model \($0) --resume \(Chat.name)" })
        #expect(chat.session?.status == .done && chat.session?.chosen == nil)
    }

    /// What was chosen shows till the agent answers: until then its file says the model of the answer before.
    @Test(.timeLimit(minutes: 1)) func aChoiceShowsTillTheAgentAnswers() async throws {
        let folder = tmp(), file = folder.appendingPathComponent("projects/-p/chats/\(Chat.name).jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        let chat = try await Chat(file: file, in: folder), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        var lines = ""
        func shown(after role: String, of model: String = "") async throws -> String? {
            let at = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            let words = #""message":{"parts":[{"text":"Hi"}]}"#
            lines += #"{"type":"\#(role)","timestamp":"\#(at)","model":"\#(model)",\#(words)}"# + "\n"
            try Data(lines.utf8).write(to: file)
            return try await c.call(SessionConversation(id: id))?.setup?.model
        }
        try await chat.turn("working")
        #expect(try await shown(after: "assistant", of: "old") == "old")
        try await chat.turn("done")
        #expect(try await c.call(SessionTune(id: id, model: "a")))
        #expect(try await shown(after: "user") == "a")
        #expect(try await shown(after: "assistant", of: "b") == "b")
    }

    /// An agent that refuses the change ends unheard: the chat never says it ended, is no news, and keeps its helpers.
    @Test(.timeLimit(minutes: 1)) func anAgentThatRefusesEndsUnheard() async throws {
        let chat = try await Chat(), c = chat.c, id = chat.id, reports = chat.d.sessions.reports
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        _ = try await c.call(SessionMarkRead(id: id))
        let helper = try await c.call(SessionCreate(cwd: chat.root.path, agent: "qwen", parent: id)).id
        let heard = OSAllocatedUnfairLock(initialState: Set<String>())
        c.onEvent = { event in
            guard let session = event as? Session, session.id == id else { return }
            heard.withLock { _ = $0.insert("\(session.status.rawValue), unread: \(session.unread) \(session.summary)") }
        }
        await #expect(throws: RPCError.self) { try await c.call(SessionTune(id: id, model: "broken")) }
        #expect(heard.withLock(\.self) == ["done, unread: false "])
        try await onOwnThread { reports.settle(within: 10) }
        #expect(chat.d.sessions.existing(helper) != nil)
    }

    /// Something else chosen while an agent that will refuse starts comes after the chat is back, and a message sent
    /// then goes to the agent that starts with that.
    @Test(.timeLimit(minutes: 1)) func aChoiceAfterOneThatIsRefusedStillComes() async throws {
        let chat = try await Chat(), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        let refused = try await chat.tuning("late")
        async let then = c.call(SessionTune(id: id, model: "b"))
        #expect(try await waitFor { chat.session.flatMap(AgentTuning.due)?.model == "b" })
        _ = try await c.call(SessionSend(id: id, text: "go on", enter: true))
        _ = try await c.call(SessionWrite(id: id, text: "\n"))
        await #expect(throws: RPCError.self) { try await refused.value }
        #expect(try await then)
        let started = ["--model late --resume", "--resume", "--model b --resume"].map { "start \($0) \(Chat.name)" }
        #expect(try await waitFor(20) { try chat.noted() == ["start "] + started + ["go on"] })
        #expect(chat.session?.chosen == nil)
    }

    /// No agent runs for a moment while the chat is opened again. What is chosen then waits for the one that comes.
    @Test(.timeLimit(minutes: 1)) func aChoiceWaitsForTheAgentThatComes() async throws {
        let chat = try await Chat(), id = chat.id, sessions = chat.d.sessions, over = DispatchSemaphore(value: 0)
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        #expect(try await waitFor { chat.session?.argv.last == Chat.name })
        let argv = try #require(chat.session?.argv)
        sessions.pauseOne(id)
        let opened = try await onOwnThread {
            try sessions.wakeLocks.withLock(id) {
                try sessions.edit(id, held: true) { $0.chosen = ChatChoice(model: "a", effort: nil) }
                let opened = Task {
                    defer { over.signal() }
                    return try await ChatReopening(sessions: sessions).openAtRest(id)
                }
                _ = over.wait(timeout: .now() + 1)   // it looks by then, and isn't over
                _ = try sessions.wake(id, argv: argv)   // as it was, like after a choice that was refused
                return opened
            }
        }
        #expect(try await opened.value)
        #expect(try await waitFor(20) { try chat.noted().last == "start --model a --resume \(Chat.name)" })
    }

    /// A chat closed, or paused, while its agent starts again stays so.
    @Test(.timeLimit(minutes: 1), arguments: [AgentStatus.exited, .paused])
    func aChatStoppedOnTheWayStaysStopped(as status: AgentStatus) async throws {
        let chat = try await Chat(), id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        let changed = try await chat.tuning("late")
        #expect(try await waitFor(20) { try chat.noted().count == 2 })
        if status == .exited {
            _ = try await chat.c.call(SessionKill(id: id))
        } else {
            chat.d.sessions.pauseOne(id)
        }
        #expect(try await changed.value)
        #expect(try await waitFor { try chat.d.store.session(id)?.status == status && chat.session == nil })
        #expect(try chat.noted().count == 2)
    }

    /// What is chosen while Codex is asked about the model chosen before goes along with it: one start for both.
    @Test(.timeLimit(minutes: 1)) func aChoiceMadeOnTheWayGoesAlong() async throws {
        let chat = try await Chat("codex"), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        async let model = c.call(SessionTune(id: id, model: "a"))
        #expect(try await waitFor(20) { try chat.noted().contains("start debug models") })
        async let effort = c.call(SessionTune(id: id, effort: "high"))
        #expect(try await waitFor { chat.session.flatMap(AgentTuning.due)?.effort == "high" })
        #expect(FileManager.default.createFile(atPath: chat.answers, contents: nil))
        let done = try await (model, effort)
        #expect(done == (true, true))
        let starts = try chat.noted().filter { !$0.contains("debug") }
        #expect(starts == ["start ", "start --model a -c model_reasoning_effort=high"])
    }

    /// What is sent once something is chosen is for the agent that comes with it.
    @Test(.timeLimit(minutes: 1)) func aMessageSentAfterAChoiceWaitsForIt() async throws {
        let chat = try await Chat(), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        _ = chat.d.sessions.existing(id)?.update { $0.chosen = ChatChoice(model: "a", effort: nil) }
        _ = try await c.call(SessionSend(id: id, text: "go on", enter: true))
        #expect(try await ChatReopening(sessions: chat.d.sessions).openAtRest(id))
        #expect(
            try await waitFor(20) {
                try chat.noted() == ["start ", "start --model a --resume \(Chat.name)", "go on"]
            })
    }

    /// A line on its way keeps a resting chat as it is for a moment: its turn begins, or a next one with what was sent
    /// in the middle of the last.
    @Test func whatIsOnItsWayComesFirst() {
        let before = Date(timeIntervalSinceNow: -4), justNow = Date(timeIntervalSinceNow: -2)
        let rows: [(String, Bool, (inout LiveSession.State) -> Void)] = [
            ("at rest", true, { _ in }), ("at work", false, { $0.record.status = .working }),
            ("its agent is only starting", false, { $0.onTrial = true }),
            ("a line sent now", false, { $0.sent("go on") }),
            ("a line sent before", true, { $0.lastSentAt = before }),
            ("one sent in the turn just over", false, { ($0.turnSent, $0.record.statusAt) = (["that too"], justNow) }),
            ("one sent in a turn over before", true, { $0.turnSent = ["that too"] }),
            ("its turn over this moment", false, { $0.record.statusAt = Date() })
        ]
        for (name, goes, change) in rows {
            var state = LiveSession.State(
                record: Session(cwd: "/", command: "qwen", agent: "qwen"),
                manifest: AgentManifest(id: "qwen", name: "Qwen", command: "qwen"), logSize: 0, callbacks: .init(),
                trail: .init(history: tmp(), session: "s"))
            state.startedUp = true
            (state.record.status, state.record.statusAt) = (.done, before)
            change(&state)
            #expect((state.rests && state.heardAll) == goes, "\(name)")
        }
    }

    /// What is chosen while the agent works or asks goes in at once when its turn is over, before a message held for
    /// that.
    @Test(.timeLimit(minutes: 1)) func aChangeWaitsForTheTurnsEnd() async throws {
        let chat = try await Chat(), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working")
        async let first = c.call(SessionTune(id: id, model: "a"))
        #expect(try await waitFor { chat.session.flatMap(AgentTuning.due)?.model == "a" })
        async let then = c.call(SessionTune(id: id, model: "b"))
        #expect(try await waitFor { chat.session.flatMap(AgentTuning.due)?.model == "b" })
        _ = try await c.call(SessionNext(id: id, add: "the next one"))
        try await chat.turn("waiting", "working", "done")
        let done = try await (first, then)
        #expect(done == (true, true))
        #expect(
            try await waitFor(20) {
                try chat.noted() == ["start ", "start --model b --resume \(Chat.name)", "the next one"]
            })
        #expect(chat.session?.chosen == nil && chat.session?.next == nil)
    }

    /// A chat with something of its agent's still running, or with words in its terminal, stays as it is.
    @Test(.timeLimit(minutes: 1), arguments: [true, false])
    func whatWouldBeLostKeepsTheChatAsItIs(typed: Bool) async throws {
        let chat = try await Chat(), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        if typed {
            chat.d.sessions.existing(id)?.userInput(Data("half a line".utf8))
        } else {
            _ = chat.d.sessions.existing(id)?.update { $0.background = ["npm run dev"] }
        }
        let refused = await #expect(throws: RPCError.self) { try await c.call(SessionTune(id: id, model: "a")) }
        #expect(refused?.isHalfTyped == typed && refused?.isStillRuns == !typed)
        #expect(chat.session?.chosen == nil)
        #expect(try chat.noted() == ["start "])
    }

    @Test(.timeLimit(minutes: 1)) func aPausedChatWakesWithTheChange() async throws {
        let chat = try await Chat(), id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        #expect(try await waitFor { chat.session?.argv.last == Chat.name })   // the conversation it wakes in
        chat.d.sessions.pauseOne(id)
        #expect(try await chat.c.call(SessionTune(id: id, model: "a")))
        #expect(try chat.d.store.session(id).flatMap(AgentTuning.due)?.model == "a")
        #expect(try chat.noted() == ["start "])   // nothing wakes for it
        _ = try chat.d.sessions.liveSession(id)
        #expect(try await waitFor(20) { try chat.noted() == ["start ", "start --resume \(Chat.name) --model a"] })
        #expect(chat.session?.chosen == nil)
    }

    /// Kelp's service is updated while a change waits: the next one goes on waiting.
    @Test(.timeLimit(minutes: 1)) func anUpdateKeepsAChangeThatWaits() async throws {
        let chat = try await Chat(), id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working")
        let asked = Task { try await chat.c.call(SessionTune(id: id, model: "a")) }
        #expect(try await waitFor { try chat.d.store.session(id).flatMap(AgentTuning.due) != nil })
        let next = try Daemon(root: chat.root)
        try next.start(adopting: try #require(chat.d.handOver()) as Handover)
        defer { next.stop() }
        _ = await asked.result   // its connection is over
        try await chat.turn("done", by: client(chat.root))
        #expect(try await waitFor(20) { try chat.noted() == ["start ", "start --model a --resume \(Chat.name)"] })
        #expect(try await waitFor { next.sessions.existing(id)?.snapshot.chosen == nil })
    }

    /// One that asks something as it starts again says so, though the chat has words, till it's answered.
    @Test(.timeLimit(minutes: 1)) func aReopenedChatSaysItsAgentAsksFirst() async throws {
        let folder = tmp(), file = folder.appendingPathComponent("projects/-p/chats/\(Chat.name).jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        let line = #"{"type":"user","timestamp":"2026-12-24T15:42:16.711Z","message":{"parts":[{"text":"Fix it"}]}}"#
        try Data((line + "\n").utf8).write(to: file)
        let chat = try await Chat(file: file, in: folder), c = chat.c, id = chat.id
        defer { chat.d.stop() }
        try await chat.turn("working", "done")
        #expect(try await c.call(SessionTune(id: id, model: "asks")))
        #expect(try await c.call(SessionConversation(id: id))?.asksFirst == true)
        _ = try await c.call(SessionWrite(id: id, base64: Data("\r".utf8).base64EncodedString()))
        #expect(
            try await waitFor(10) {
                let read = try await c.call(SessionConversation(id: id))
                return read?.asksFirst == nil && read?.turns.map(\.text) == ["Fix it"] && read?.setup?.model == "asks"
            })
    }
}
