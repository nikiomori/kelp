import AgentData
import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// A chat taken back to an earlier turn under its own id (`session.goBack`), and the version it left.

private let copy = "11111111-2222-4333-8444-555555555555"

/// Claude Code's stand-in: asked for a copy it makes one, once `slow` is gone, or fails with `broken`; in a terminal it
/// says what it was started with and waits, or quits at once when that is a copy and `quits` is there.
private struct Fixture {
    let dir = tmp(), cwd: String, d: Daemon, c: RPCClient, chat: Session, folder: URL
    var log: URL { dir.appendingPathComponent("log") }

    init(cwd: String = tmp().path) async throws {
        self.cwd = cwd
        let file = dir.appendingPathComponent("claude")
        try #"""
        #!/bin/sh
        cd '\#(dir.path)'
        if [ "$1" = "-p" ]; then
          printf '%s\n' "$2" > named
          while [ -f slow ]; do sleep 0.05; done
          [ -f broken ] && { echo "no such message" >&2; exit 1; }
          echo '{"session_id":"\#(copy)"}'; exit 0
        fi
        echo "$@" >> log
        case "$*" in *\#(copy)*) [ -f quits ] && exit 1;; esac
        printf 'ready\n> '
        exec cat > typed
        """#.write(to: file, atomically: true, encoding: .utf8)
        chmod(file.path, 0o755)
        var claude = AgentManifest(id: "claude", name: "claude", command: file.path)
        (claude.transcript, claude.sessionIdFlag, claude.resumeIdFlag) = (.claude, "--session-id", "--resume")
        (d, c, _) = try daemon(agents: [claude])
        let projects = dir.appendingPathComponent("projects"), sessions = dir.appendingPathComponent("sessions")
        d.agentUsage.conversations.homes.withLock { $0 = (projects, sessions) }
        chat = try await c.call(SessionCreate(cwd: cwd, agent: "claude", title: "Uploads"))
        folder = ClaudeHistory.folder(cwd: cwd, root: projects)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try say(["Add a retry", "Move the timer"], in: conversation)
        try say(["Add a retry"], in: copy)
        #expect(try await rests())
    }
    var conversation: String { chat.argv.last { UUID(uuidString: $0) != nil } ?? "" }

    func say(_ prompts: [String], in id: String) throws {
        let lines = prompts.enumerated().map { index, prompt in
            #"""
            {"type":"user","uuid":"u\#(index)","parentUuid":"a\#(index - 1)","message":{"content":"\#(prompt)"}}
            {"type":"assistant","uuid":"a\#(index)","parentUuid":"u\#(index)","message":{"content":[{"type":"text","text":"Done."}]}}

            """#
        }
        try lines.joined().write(to: folder.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
    }
    func rests() async throws -> Bool {
        try await waitFor(30) { d.sessions.existing(chat.id)?.startedUp == true }
    }
    func row() async throws -> Session? { try await c.call(SessionList()).first { $0.id == chat.id } }
    func shown() async throws -> [String]? {
        try await c.call(SessionConversation(id: chat.id))?.turns.filter { $0.role == .user }.map(\.text)
    }
    func put(_ name: String) throws { try Data().write(to: dir.appendingPathComponent(name)) }
    func has(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path)
    }
    /// A turn, at whose end `text` goes in once the agent was silent for a moment. For one that is `loud` it never is.
    func turn(waits text: String, loud: Bool = false) async throws {
        if loud { d.sessions.existing(chat.id)?.state.withLock { $0.lastOutputAt = .distantFuture } }
        _ = try await c.call(SessionHook(id: chat.id, event: "working", hookName: "UserPromptSubmit"))
        _ = try await c.call(SessionNext(id: chat.id, add: text))
        _ = try await c.call(SessionHook(id: chat.id, event: "done", hookName: "Stop"))
    }
    /// What was typed to the agent that runs now.
    func typed() -> String {
        (try? String(contentsOf: dir.appendingPathComponent("typed"), encoding: .utf8)) ?? ""
    }
}

/// What the agent left running ends with it once the user was told so, and only that: an agent it started never does.
@Test(
    arguments: [
        (nil, false, false), ([], false, false), (["npm run dev"], false, true), (["npm run dev"], true, false),
        (["npm run dev", "make watch"], false, true)
    ] as [([String]?, Bool, Bool)])
func aChatGoesBackOverWhatItsUserLetsEnd(told: [String]?, helped: Bool, goes: Bool) async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    let live = try #require(f.d.sessions.existing(f.chat.id))
    let shell = JSONValue.object(["type": "shell", "id": "s", "command": "npm run dev"])
    _ = live.stop(
        [shell] + (helped ? [.object(["type": "subagent"])] : []), goal: nil, serving: ["npm run dev"], asks: helped)
    #expect(try await waitFor { try await f.row()?.status == .done })
    #expect(live.snapshot.background == ["npm run dev"])
    let back = SessionGoBack(id: f.chat.id, after: "a0", answers: 1, files: 0, ends: told)
    if goes {
        #expect(try await f.c.call(back))
        let row = try #require(try await f.row())
        #expect(row.argv.contains(copy) && row.background?.isEmpty != false)
    } else {
        let refused = await #expect(throws: RPCError.self) { try await f.c.call(back) }
        #expect(refused?.isStillRuns == true && !f.has("named"))
    }
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}

/// The chat keeps its id and name and goes on in a copy that ends with the turn named; the version it left can be
/// opened as a chat of its own, also after a restart.
@Test func aChatGoesBackToAnEarlierTurnUnderItsId() async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    #expect(try await f.shown() == ["Add a retry", "Move the timer"])
    #expect(try await f.c.call(SessionGoBack(id: f.chat.id, after: "a0", answers: 1, files: 3)))
    let row = try #require(try await f.row())
    #expect(row.title == "Uploads" && row.argv.contains(copy) && !row.argv.contains(f.conversation))
    #expect([.idle, .done].contains(row.status))
    #expect(
        try String(contentsOf: f.dir.appendingPathComponent("named"), encoding: .utf8)
            == "/rename Uploads\(ForkPoints.unseen)\n")
    let left = try #require(row.earlier?.first)
    #expect(left.conversation == f.conversation && left.answers == 1 && left.files == 3)
    #expect(try await f.shown() == ["Add a retry"])
    _ = try await f.c.call(SessionSend(id: f.chat.id, text: "Keep the timer", enter: true))
    #expect(try await waitFor(20) { f.typed().contains("Keep the timer") })

    await #expect(throws: RPCError.self) { try await f.c.call(SessionFork(id: f.chat.id, earlier: copy)) }
    let again = try await f.c.call(SessionRestart(id: f.chat.id))
    #expect(again.earlier == row.earlier)
    let version = try await f.c.call(SessionFork(id: again.id, earlier: left.conversation))
    #expect(version.argv.suffix(3) == ["--resume", f.conversation, "--fork-session"])
    for id in [again.id, version.id] { _ = try await f.c.call(SessionKill(id: id)) }
}

/// Claude Code names a copy's own file with the first message sent in it, and writes what was said there a moment
/// later. Until then the chat shows the words of the conversation it was made from. After /clear it shows none.
@Test func aChatTakenBackIsNeverEmpty() async throws {
    let f = try await Fixture(), own = "22222222-2222-4333-8444-555555555555"
    defer { f.d.stop() }
    func begins(_ id: String) async throws {
        var hook = SessionHook(id: f.chat.id, event: "working", hookName: "UserPromptSubmit")
        hook.transcript = f.folder.appendingPathComponent(id + ".jsonl").path
        _ = try await f.c.call(hook)
    }
    #expect(try await f.c.call(SessionGoBack(id: f.chat.id, after: "a0", answers: 1, files: 0)))
    try await begins(own)
    #expect(try await f.shown() == ["Add a retry"])
    try #"{"type":"custom-title","customTitle":"Uploads"}"#.write(
        to: f.folder.appendingPathComponent(own + ".jsonl"), atomically: true, encoding: .utf8)
    #expect(try await f.shown() == ["Add a retry"])
    try f.say(["Add a retry", "Keep the timer"], in: own)
    #expect(try await f.shown() == ["Add a retry", "Keep the timer"])
    try await begins("33333333-2222-4333-8444-555555555555")
    #expect(try await f.shown() == [])
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}

/// What waited for the end of a turn that left the chat is the user's to send from then on. What waits for the next
/// one's end goes in then.
@Test func whatWaitedStaysTheUsersToSend() async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    try await f.turn(waits: "So, shall we?", loud: true)
    #expect(try await f.c.call(SessionGoBack(id: f.chat.id, after: "a0", answers: 1, files: 0)))
    #expect(try await f.row()?.next == ["So, shall we?"])
    _ = try await f.c.call(SessionSend(id: f.chat.id, text: "Keep the timer", enter: true))
    try await f.turn(waits: "And test it")
    #expect(try await waitFor(20) { f.typed().contains("And test it") })
    let row = try #require(try await f.row())
    #expect(row.next == ["So, shall we?"] && row.nextHeld == 1 && !f.typed().contains("shall we"))
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}

/// Before its first message was answered there is nothing to copy: it starts anew, with the same settings. Its turn may
/// have been stopped just now, and its prompt be back a moment later.
@Test func aChatGoesBackToItsStart() async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    let ls = try #require(f.d.sessions.existing(f.chat.id))
    ls.state.withLock { $0.tuning = true }   // Kelp reads its field after a stop
    async let went = f.c.call(SessionGoBack(id: f.chat.id, after: nil, answers: 2, files: 0))
    for _ in 1...20 { _ = try await f.row() }   // the daemon has heard that by now
    ls.state.withLock { $0.tuning = false }
    #expect(try await went)
    let row = try #require(try await f.row())
    #expect(row.argv.dropLast() == f.chat.argv.dropLast() && row.argv.last != f.chat.argv.last)
    #expect(row.earlier?.map(\.conversation) == [f.conversation])
    #expect(try await f.shown() ?? [] == [])
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}

/// Whatever fails, the chat is as it was: in its conversation, with its plan, and with what waits for its turn's end
/// waiting for that. No copy was made, or the agent quits in it.
@Test(arguments: ["broken", "quits"]) func aChatThatCantGoBackStaysAsItWas(why: String) async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    try f.put(why)
    try await f.turn(waits: "And test it", loud: true)
    let plan = SessionPlan([.init("Move the timer", .done), .init("Test it", .todo)])
    _ = f.d.sessions.existing(f.chat.id)?.update { $0.plan = plan }
    let back = SessionGoBack(id: f.chat.id, after: "a0", answers: 1, files: 0)
    let refused = await #expect(throws: RPCError.self) { try await f.c.call(back) }
    #expect(refused?.isNotStarted == (why == "quits"))
    #expect(try await f.rests())
    #expect(try await f.shown() == ["Add a retry", "Move the timer"])
    let row = try #require(try await f.row())
    #expect(row.earlier == nil && row.plan == plan && row.nextHeld == nil)
    if why == "quits" { #expect(try await waitFor(20) { f.typed().contains("And test it") }) }
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}

/// What is sent while the chat goes back, from the phone or by another agent, is for the agent that comes: the one
/// that leaves would begin a turn with it. The files go back with the chat, before that agent hears anything. Whatever
/// fails, they stay as they are, and so do they with what the user `saved` while the copy was made.
@Test(arguments: ["slow", "broken", "quits", "saved"]) func theFilesGoBackWithTheChatAlone(why: String) async throws {
    let f = try await Fixture(cwd: makeRepo()), file = URL(fileURLWithPath: f.cwd + "/a.txt")
    defer { f.d.stop() }
    let ls = try #require(f.d.sessions.existing(f.chat.id))
    ls.noteTurn(.working)
    await ls.turnWorkDone()
    let turn = try #require(try await f.c.call(SessionTurns(id: f.chat.id)).first)
    try "a retry\n".write(to: file, atomically: true, encoding: .utf8)
    ls.noteTurn(.idle)
    for name in ["slow", why] { try f.put(name) }
    let seen = try await f.c.call(SessionTurnUndo(id: f.chat.id, turn: turn.id)).state
    let back = SessionGoBack(id: f.chat.id, after: "a0", answers: 1, files: 1, undo: turn.id, state: seen)
    async let went = f.c.call(back)
    #expect(try await waitFor(20) { f.has("named") })
    _ = try await f.c.call(SessionSend(id: f.chat.id, text: "Keep the timer", enter: true))
    func text() throws -> String { try String(contentsOf: file, encoding: .utf8) }
    #expect(try text() == "a retry\n")
    let kept = why == "saved" ? "two retries\n" : "a retry\n"
    try kept.write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.removeItem(at: f.dir.appendingPathComponent("slow"))
    let isBack = (try? await went) == true
    #expect(isBack == (why == "slow") && f.d.sessions.existing(f.chat.id) != nil)
    #expect(try text() == (isBack ? "hello\n" : kept))
    #expect(try await (f.row()?.earlier != nil) == ["slow", "saved"].contains(why))
    #expect(try await waitFor(20) { f.typed().contains("Keep the timer") })
    if isBack {
        let sent = f.d.sessions.existing(f.chat.id)?.state.withLock(\.lastSentAt) ?? .distantPast
        let written = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        #expect(try #require(written) < sent)
    }
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}

/// Work goes on: an agent mid-turn isn't stopped by it. Nor is a draft lost that waits in the field of one at rest.
@Test(arguments: [AgentStatus.working, .idle]) func aBusyChatDoesntGoBack(status: AgentStatus) async throws {
    let f = try await Fixture()
    defer { f.d.stop() }
    let ls = try #require(f.d.sessions.existing(f.chat.id))
    _ = ls.update { $0.status = status }
    ls.state.withLock { $0.kept.draftWaiting = status == .idle }
    await #expect(throws: RPCError.self) {
        try await f.c.call(SessionGoBack(id: f.chat.id, after: "a0", answers: 1, files: 0))
    }
    #expect(f.d.sessions.existing(f.chat.id) === ls && !f.has("named"))   // no copy was made for nothing
    _ = try await f.c.call(SessionKill(id: f.chat.id))
}
