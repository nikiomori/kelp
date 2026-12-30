import AgentData
import Agents
import Core
import Foundation
import GRDB

/// The message an agent was writing when its turn was cut short. Codex and Copilot write one to their file only once
/// it is finished, and most that die in one never do, so the chat was without it from the next prompt on, while the
/// terminal still had it. And why, of a turn that failed: Qwen Code never writes it, and Kilo Code takes it out again.
/// Limit: of an agent whose words are read off its screen, what it was writing as it died is kept only if its chat was
/// on screen.
struct StoppedWords: Codable {
    /// When the turn began, and when it was cut short.
    let began: Date, at: Date, text: String
    var failed: String?
}

extension Store {
    /// A session's, oldest first. They are in its row but not in its record, which goes out with each of its events.
    func stoppedWords(of session: String) throws -> [StoppedWords] {
        let text = try db.read {
            try String.fetchOne($0, sql: "SELECT stopped FROM session WHERE id = ?", arguments: [session])
        }
        return try text.map { try JSONDecoder().decode([StoppedWords].self, from: Data($0.utf8)) } ?? []
    }

    func keep(_ words: [StoppedWords], for session: String) throws {
        guard !words.isEmpty else { return }
        let text = String(decoding: try JSONEncoder().encode(Array(words.suffix(20))), as: UTF8.self)
        try db.write { try $0.execute(sql: "UPDATE session SET stopped = ? WHERE id = ?", arguments: [text, session]) }
    }
}

extension LiveSession {
    /// Asked as a turn is cut short, before it counts as over.
    func keepStopped(in store: Store) {
        let session = snapshot
        guard let began = turnStarted else { return }
        Log.session.attempt("keeping what a stopped agent wrote") {
            let isDrawn = DrawnWords.agents.contains(session.agent ?? "")
            let text = try (isDrawn ? said.last(of: self) : saying.last) ?? ""
            let failed = session.status == .error && session.limitHit == nil ? session.summary : ""
            guard !text.isEmpty || !failed.isEmpty else { return }
            let words = StoppedWords(began: began, at: Date(), text: text, failed: failed.isEmpty ? nil : failed)
            try store.keep(store.stoppedWords(of: session.id) + [words], for: session.id)
            state.withLock { $0.stoppedWords += 1 }
        }
    }
}

extension SessionConversation.Conversation {
    /// Puts each under the prompt it answers, unless the agent's file has it: many do. The prompt may be gone, in a
    /// chat that went back to an earlier turn or on in another conversation.
    mutating func add(_ stopped: [StoppedWords]) {
        for one in stopped {
            guard let prompt = turns.lastIndex(where: { $0.role == .user && ($0.at ?? .distantFuture) <= one.at }),
                let asked = turns[prompt].at, asked > one.began - 5   // Kelp hears of it within the second
            else { continue }
            let answer = turns[(prompt + 1)...].prefix { $0.role != .user }, said = answer.filter { $0.role == .agent }
            // Its turn was over before this one began, whose prompt has left the chat.
            if said.contains(where: { $0.over != nil && ($0.ended ?? $0.at ?? one.began) < one.began }) { continue }
            var kept: [SessionConversation.Turn] = []
            func keep(_ role: SessionConversation.Role, _ text: String) {
                let id = "stopped-\(role)-\(one.at.timeIntervalSince1970)"
                kept.append(.init(id: id, role: role, text: text, at: one.at))
            }
            if !one.text.isEmpty, !said.contains(where: { Self.isDrawn($0.text, as: one.text) }) {
                keep(.agent, one.text)
                (kept[0].ended, kept[0].over) = (one.at, false)
            }
            if let failed = one.failed, let note = ConversationTurns.failed(failed),
                !said.contains(where: { $0.text.hasSuffix(failed) }),
                !answer.contains(where: { $0.note?.kind == .requestFailed })
            {
                keep(.did, note.words)
                kept[kept.count - 1].note = note
            }
            // Before what came later: Kilo Code goes on by itself once it has made a full conversation shorter. The
            // request that failed amid them comes after them.
            let end = answer.firstIndex { ($0.at ?? one.at) > one.at } ?? answer.endIndex
            turns.insert(contentsOf: kept, at: end - (answer[..<end].last?.note?.kind == .requestFailed ? 1 : 0))
        }
    }

    /// By the letters they begin or end with: a file writes a message a little differently than a screen shows it.
    private static func isDrawn(_ written: String, as drawn: String) -> Bool {
        func first(_ text: some Sequence<Character>) -> String {
            String(text.lazy.filter { $0.isLetter || $0.isNumber }.prefix(40))
        }
        return first(written).hasPrefix(first(drawn)) || first(written.reversed()).hasPrefix(first(drawn.reversed()))
    }
}
