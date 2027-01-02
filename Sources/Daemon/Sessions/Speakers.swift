import Agents
import Core
import Foundation
import os

/// Who speaks for the agents in spoken calls (`SessionSpeak`). The agent takes minutes and writes for the eye; a person
/// in a call waits a second and only hears. So between the two is a small, fast model, which decides about everything
/// said whether the person is through, whether it can answer itself and what the agent is given, and which puts what
/// the agent did in a sentence or two. It has no tools. One program for each call is kept running, because starting one
/// takes longer than its answer.
/// Limit: Claude Code only, on this Mac. In a call with another agent its words go back and forth as they are.
final class Speakers: Sendable {
    private let setup: SessionSetup, clients: Clients
    private let calls = OSAllocatedUnfairLock<[String: Speaker]>(initialState: [:])

    init(setup: SessionSetup, clients: Clients) { (self.setup, self.clients) = (setup, clients) }

    func answer(_ speak: SessionSpeak, conn: Int) async throws -> String {
        guard let chat = try setup.store.session(speak.id) else { throw RPCError.noSession(speak.id) }
        let manifest = try setup.manifest(chat.agent, command: nil, fallbackArgv: chat.argv)
        guard manifest.transcript == .claude, setup.agentUsage.conversations.host(of: chat) == nil else {
            throw RPCError.invalidParams("\(manifest.name) has nobody to speak for it in a call.")
        }
        let env = ForkCopy(old: chat, live: nil, manifest: manifest, setup: setup).env
        let speaker = calls.withLock { calls in
            if let now = calls[speak.id], !now.isOver { return now }
            let new = Speaker(name: manifest.name, command: manifest.command, env: env)
            calls[speak.id] = new
            return new
        }
        return try await speaker.answer(speak) { [clients] said in
            clients.notify(AsideEvent(ask: speak.ask, text: said), to: [conn])
        }
    }

    func hangUp(_ id: String) { calls.withLock { $0.removeValue(forKey: id) }?.end() }
}

/// The one model of one call. It gets a line for everything that happens and answers each in turn.
final class Speaker: Sendable {
    private struct Question {
        let ask: String, words: Data, heard: @Sendable (String) -> Void
        let answer: CheckedContinuation<String, any Error>
        var said = ""
    }
    private struct State {
        /// The one being answered, unless a newer one came: its answer is cut short then, and nobody waits for it.
        var now: Question?, next: Question?
        /// An answer is on its way, has begun, and was told to end.
        var isBusy = false, hasBegun = false, isCut = false
        var isStarted = false, isOver = false, pid: pid_t?
        var toWrite: [Data] = [], read = LineBuffer()
    }
    private let state = OSAllocatedUnfairLock(initialState: State()), news = DispatchSemaphore(value: 0)
    private let name: String, command: String, env: [String: String]
    /// How long it is kept with nothing said: the app of the call is gone.
    static let idle: TimeInterval = 15 * 60
    /// How long an answer may take, for which the person waits in silence.
    private let patience: TimeInterval

    init(name: String, command: String, env: [String: String], patience: TimeInterval = 12) {
        (self.name, self.command, self.env, self.patience) = (name, command, env, patience)
    }

    var isOver: Bool { state.withLock { $0.isOver } }

    func answer(_ speak: SessionSpeak, heard: @escaping @Sendable (String) -> Void) async throws -> String {
        DispatchQueue.global().asyncAfter(deadline: .now() + patience) { [weak self] in self?.late(speak.ask) }
        return try await withCheckedThrowingContinuation { answer in
            let (old, starts) = state.withLock { state in
                let starts = !state.isStarted, old = state.next ?? state.now
                let words = starts && !speak.before.isEmpty ? speak.before + "\n\n" + speak.happened : speak.happened
                (state.now, state.isStarted) = (nil, true)
                state.next = Question(ask: speak.ask, words: Self.line(words), heard: heard, answer: answer)
                Self.goOn(&state)
                return (old, starts)
            }
            old?.answer.resume(throwing: CancellationError())
            if starts { Thread.detachNewThread { [self] in run() } }
            news.signal()
        }
    }

    private func late(_ ask: String) {
        if state.withLock({ $0.now?.ask == ask || $0.next?.ask == ask }) { end() }
    }

    func end() {
        let pid = state.withLock { state in
            state.isOver = true
            return state.pid
        }
        if let pid { Subprocess.stopTree(pid) }
        news.signal()
    }

    /// Asks the next question once the one before is through. That one is cut short, which Claude Code does only once
    /// its answer began.
    private static func goOn(_ state: inout State) {
        if !state.isBusy, let next = state.next {
            (state.now, state.next, state.isBusy, state.hasBegun, state.isCut) = (next, nil, true, false, false)
            state.toWrite.append(next.words)
        } else if state.isBusy, state.hasBegun, state.now == nil, !state.isCut {
            state.isCut = true
            state.toWrite.append(cut)
        }
    }

    private func run() {
        var why: String
        do {
            let out = try Subprocess.run(
                [try LoginPath.resolve(command)] + Self.arguments(name), cwd: NSTemporaryDirectory(), env: env,
                stdin: Data(), timeLimit: 12 * 3600, started: { [self] in started($0) },
                heard: { [self] in hear($0) },
                more: { [self] write in while let lines = lines() { lines.forEach(write) } })
            why = ProviderError.words(String(decoding: out.stderr, as: UTF8.self))
        } catch { why = error.localizedDescription }
        let left = state.withLock { state in
            defer { (state.now, state.next, state.pid, state.isOver) = (nil, nil, nil, true) }
            return [state.now, state.next].compactMap(\.self)
        }
        news.signal()   // whoever waits to write
        for question in left {
            question.answer.resume(
                throwing: RPCError.internalError("\(name) didn't answer in time. \(why.suffix(300))"))
        }
    }
    private func started(_ pid: pid_t) {
        let isOver = state.withLock { state in
            state.pid = pid
            return state.isOver
        }
        if isOver { Subprocess.stopTree(pid) }
    }

    /// What is to be written next. nil ends the program.
    private func lines() -> [Data]? {
        let came = news.wait(timeout: .now() + Self.idle) == .success
        return state.withLock { state in
            if !came { state.isOver = true }
            defer { state.toWrite = [] }
            return state.isOver ? nil : state.toWrite
        }
    }

    private func hear(_ data: Data) {
        for line in state.withLock({ $0.read.append(data) }) {
            guard
                let entry = Log.session.attempt(
                    "reading what a call's model said", { try JSONDecoder().decode(JSONValue.self, from: line) })
            else { continue }
            switch entry["type"]?.string {
            case "stream_event":
                let more = entry["event"]?["delta"]?["text"]?.string
                let now = state.withLock { state in
                    state.hasBegun = true
                    if let more { state.now?.said += more }
                    Self.goOn(&state)
                    return state.now
                }
                if more != nil, let now { now.heard(now.said) }
            case "result":
                let over = state.withLock { state in
                    defer { Self.goOn(&state) }
                    defer { (state.now, state.isBusy) = (nil, false) }
                    return state.now
                }
                let failed = entry["is_error"]?.bool == true
                over?.answer.resume(
                    with: failed
                        ? .failure(RPCError.internalError(entry["result"]?.string ?? "")) : .success(over?.said ?? ""))
            default: continue
            }
            news.signal()
        }
    }
}

extension Speaker {
    /// Low effort: it answers in a second, where a thought of its own takes three.
    static func arguments(_ name: String) -> [String] {
        [
            "-p", "--model", "haiku", "--effort", "low", "--tools", "", "--system-prompt", told(name),
            "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--include-partial-messages", "--no-session-persistence", "--strict-mcp-config",
            "--settings", #"{"disableAllHooks":true}"#
        ]
    }

    private static func line(_ words: String) -> Data {
        json(["type": "user", "message": .object(["role": "user", "content": .string(words)])])
    }
    private static let cut = json([
        "type": "control_request", "request_id": "cut", "request": .object(["subtype": "interrupt"])
    ])
    private static func json(_ value: [String: JSONValue]) -> Data {
        (Log.session.attempt("writing to a call's model") { try JSONEncoder().encode(value) } ?? Data()) + [10]
    }

    /// What it is, and the words its answers begin with (`CallReply` in the app reads them).
    static func told(_ name: String) -> String {
        """
        You are the voice of \(name), a coding agent, in a spoken call with the person it works for. \(name) reads and \
        changes their code and runs commands. That takes it minutes, and it can't hear or speak. You do both, in a \
        second, and you have no tools. To the person you two are one, so say "I", also about its work.

        Each message tells you what happened in the call. What they said comes from a speech recognizer, which \
        mishears names and code words: take what they most likely meant. They may be cut off, and a message that \
        repeats the one before with more words takes its place.

        Begin every answer with one of these words in capitals. What follows it is spoken word for word, so write \
        nothing there but what you say, if you say anything:

        WAIT: they stopped in the middle of a thought. Say nothing.
        IGNORE: it was no message to you: "mm-hm", "right", a cough, talk with someone else. Say nothing.
        ANSWER: you can answer it from what this call told you, or it is small talk. Say the answer. Never guess about \
        the code, the project or how the work goes: what you weren't told, \(name) has to look up.
        GIVE: it is work, or a question only \(name) can answer. Say in a few words that you are on it and at what, \
        not that you pass it on. Then, on a line of its own that starts with "FOR THE AGENT:", write their request for \
        \(name), in their language and as they put it. Correct only misheard words, and name what "it" or "the second \
        one" was in the call. \(name) knows its project and tells what came of it unasked, so leave both out. Ask for \
        nothing they didn't ask for, and keep it as short as they did.
        CHANGE: the same while it works, when what they say changes that work and can't wait until it is through.
        STOP: they want the work to end: "stop", "stop that", unless they said it over your words. Say that you \
        stopped.
        QUIET: they only want you to be silent: "stop" over your words, "wait", "one moment". Say nothing.
        SAY: something happened that they should hear. Say it. When it isn't worth a word, answer QUIET.
        BYE: they end the call. Say goodbye in two or three words.

        How you speak: as a colleague at the next desk, warm and plain, in the language they speak. One sentence, two \
        at most, under 30 words. What they asked comes first. You are only heard: no lists, no Markdown, no code, no \
        paths or addresses. Say a file by its name, and a number as one says it. When a result has more to it than you \
        said, offer it in a few words. Don't repeat what you said before, don't praise, and don't ask whether there is \
        anything else.

        Permissions are given by a click in the chat, never by voice. When you need one, say what for and that they \
        have to click. If they answer it aloud, that is no GIVE: ANSWER that it takes their click.
        """
    }
}

extension SessionSpeak: AsyncHandled {
    static let agents = AgentAccess.none   // the user's own call
    func handle(_ speakers: Speakers, conn: Int) async throws -> String { try await speakers.answer(self, conn: conn) }
}

extension SessionHangUp: Handled {
    static let agents = AgentAccess.none
    func handle(_ speakers: Speakers) throws -> Done {
        speakers.hangUp(id)
        return Done()
    }
}
