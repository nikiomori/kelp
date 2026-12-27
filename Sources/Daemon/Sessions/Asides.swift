import AgentData
import Agents
import Core
import Foundation
import os

/// The questions asked beside the chats' work (`session.aside`). A copy of the chat's conversation answers each one and
/// ends: it may change nothing, and the chat goes on without hearing of it.
/// Limit: the copies stay in the agent's own folder (Kelp doesn't write in ~/.claude or ~/.codex), unlisted there.
final class Asides: Sendable {
    private struct State {
        /// The programs that answer now, by the question, and the questions stopped before theirs began.
        var running: [String: pid_t] = [:], stopped: Set<String> = []
        /// The conversations that answered, each with its chat.
        var made: [String: String] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let live: SessionTable, setup: SessionSetup, clients: Clients, offloads: Slots
    static let timeLimit: TimeInterval = 300

    init(live: SessionTable, setup: SessionSetup, clients: Clients, offloads: Slots) {
        self.live = live
        self.setup = setup
        self.clients = clients
        self.offloads = offloads
    }

    /// Whether `conversation` answered a question about the chat `id`, since kelpd started.
    func answered(_ conversation: String, of id: String) -> Bool { state.withLock { $0.made[conversation] == id } }

    func stop(_ ask: String) {
        let pid = state.withLock { state in
            if state.running[ask] == nil { state.stopped.insert(ask) }
            return state.running[ask]
        }
        if let pid { Subprocess.stopTree(pid) }
    }

    func answer(_ aside: SessionAside, conn: Int) throws -> SessionAside.Answer {
        guard let old = try setup.store.session(aside.id) else { throw RPCError.noSession(aside.id) }
        let manifest = try setup.manifest(old.agent, command: nil, fallbackArgv: old.argv)
        let copy = ForkCopy(old: old, live: live[aside.id], manifest: manifest, setup: setup)
        if let more = aside.conversation, !answered(more, of: aside.id) {
            throw RPCError.invalidParams("That answer can't be asked about any more. Ask again.")
        }
        guard let conversation = aside.conversation ?? copy.conversation else {
            throw RPCError.invalidParams("\(manifest.name)'s chat has no conversation here to ask about yet.")
        }
        let codex = manifest.transcript == .codex, program = try LoginPath.resolve(manifest.command)
        let words = OSAllocatedUnfairLock(initialState: AsideWords())
        let clients = clients
        let run = { (older: Bool) in
            try Subprocess.run(
                Self.arguments(
                    program, codex: codex, conversation, Self.prompt(aside), more: aside.conversation != nil,
                    older: older),
                cwd: old.cwd, env: copy.env, stdin: Data(), timeLimit: Self.timeLimit,
                started: { [self] pid in started(aside.ask, pid) },
                heard: { data in
                    let said = words.withLock { $0.hear(data) ? $0.text : nil }
                    if let said { clients.notify(AsideEvent(ask: aside.ask, text: said), to: [conn]) }
                })
        }
        defer {
            state.withLock {
                $0.running[aside.ask] = nil
                $0.stopped.remove(aside.ask)
            }
        }
        let out = codex ? try run(false) : try SessionRecap.ask(run)
        let said = words.withLock(\.self)
        guard out.status == 0, said.failure == nil, !said.text.isEmpty, let made = said.conversation else {
            let why = said.failure ?? String(decoding: out.stderr, as: UTF8.self)
            let short = String(why.trimmingCharacters(in: .whitespacesAndNewlines).suffix(300))
            throw RPCError.internalError(
                out.timedOut
                    ? "\(manifest.name) took too long to answer."
                    : "\(manifest.name) didn't answer." + (short.isEmpty ? "" : " " + short))
        }
        state.withLock { $0.made[made] = aside.id }
        return .init(text: said.text, conversation: made)
    }

    /// Notes the program that answers `ask`, and stops it when the question was taken back meanwhile.
    private func started(_ ask: String, _ pid: pid_t) {
        let stopped = state.withLock { state in
            state.running[ask] = pid
            return state.stopped.contains(ask)
        }
        if stopped { Subprocess.stopTree(pid) }
    }

    /// The question as the copy gets it. How to answer comes with each one, because Claude Code keeps a conversation's
    /// first system prompt. It stands first, so a question isn't read as a slash command or an option, in a tag that
    /// chats leave out, for the copy opened as one.
    static func prompt(_ aside: SessionAside) -> String {
        let how = "Asked aside: answer this one in a few sentences from what you know already, and change nothing."
        let quote = aside.quote.map { "> " + $0.replacingOccurrences(of: "\n", with: "\n> ") }
        return ["<kelp-aside>\(how)</kelp-aside>", quote, aside.question].compactMap(\.self).joined(separator: "\n\n")
    }

    /// Claude Code's tools are refused, not taken away, so the conversation is read from the cache
    /// (`SessionRecap.arguments`). Codex may read files and nothing else.
    static func arguments(
        _ program: String, codex: Bool, _ conversation: String, _ prompt: String, more: Bool, older: Bool = false
    ) -> [String] {
        if codex {
            return [
                program, "exec", "--sandbox", "read-only", "--json", "--skip-git-repo-check", more ? "resume" : "fork",
                conversation, prompt
            ]
        }
        return [program, "-p", prompt, "--resume", conversation] + (more ? [] : ["--fork-session"])
            + ["--output-format", "stream-json", "--verbose", "--include-partial-messages"]
            + SessionRecap.withoutTools(older: older)
    }
}

/// What Claude Code (`--output-format stream-json`) or Codex (`exec --json`) prints as it answers, line by line.
struct AsideWords {
    /// All it said so far, each message a paragraph of its own.
    private(set) var text = ""
    private(set) var conversation: String?, failure: String?
    private var rest = Data()

    /// Takes the next piece of the output, and returns whether it said more.
    mutating func hear(_ data: Data) -> Bool {
        let before = text
        rest += data
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(rest[rest.startIndex..<end])
            rest = Data(rest[rest.index(after: end)...])
            do { take(try JSONDecoder().decode(JSONValue.self, from: line)) } catch {
                Log.session.debug("a line of an answer isn’t JSON: \(error.localizedDescription)")
            }
        }
        return text != before
    }

    private mutating func take(_ entry: JSONValue) {
        switch entry["type"]?.string {
        case "system": conversation = entry["session_id"]?.string ?? conversation
        case "stream_event":
            let event = entry["event"]
            switch event?["type"]?.string {
            case "content_block_start" where event?["content_block"]?["type"]?.string == "text": paragraph()
            case "content_block_delta": text += event?["delta"]?["text"]?.string ?? ""
            default: break
            }
        case "result" where entry["is_error"]?.bool == true:
            failure = entry["result"]?.string ?? entry["errors"]?.array?.first?.string ?? ""
        case "thread.started": conversation = entry["thread_id"]?.string
        case "item.completed" where entry["item"]?["type"]?.string == "agent_message":
            paragraph()
            text += entry["item"]?["text"]?.string ?? ""
        case "turn.failed": failure = entry["error"]?["message"]?.string ?? ""
        default: break
        }
    }

    private mutating func paragraph() {
        if !text.isEmpty { text += "\n\n" }
    }
}

extension SessionAside: AsyncHandled {
    static let agents = AgentAccess.none   // the user's own question; an agent asks another with `kelp session`
    func handle(_ asides: Asides, conn: Int) async throws -> Answer {
        try await asides.run(self, conn: conn)
    }
}

extension SessionAsideStop: Handled {
    static let agents = AgentAccess.none
    func handle(_ asides: Asides) throws -> Done {
        asides.stop(ask)
        return Done()
    }
}

extension Asides {
    func run(_ aside: SessionAside, conn: Int) async throws -> SessionAside.Answer {
        try await offloads.run { try self.answer(aside, conn: conn) }
    }
}
