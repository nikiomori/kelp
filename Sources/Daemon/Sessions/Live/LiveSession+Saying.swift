import AgentData
import Agents
import Core
import Foundation

/// The agent's words as it shows them, for the chat view, until its conversation's file has them.
extension LiveSession {
    /// One message, in the pieces its hooks brought. They may come out of order, as the agent waits for none of them.
    struct Saying {
        let message: String
        /// Whether a tool call came after it, so that nothing broke it off.
        var isWhole = false
        /// What stands in its place since the turn's end (`end`).
        var reply: String?
        private var pieces: [Int: (text: String, at: Date)] = [:]
        /// A piece still missing this long after a later one came isn't coming: its hook was stopped.
        static let lost: TimeInterval = 1

        init(message: String) { self.message = message }
        mutating func add(_ words: SessionHook.Words, at: Date = Date()) {
            // Qwen Code sends all of it each time, and a shorter one that comes late is older.
            guard pieces[words.index]?.text.count ?? 0 <= words.text.count else { return }
            pieces[words.index] = (words.text, at)
        }

        /// Up to a piece that may still come, and past one that is lost.
        func text(_ now: Date = Date()) -> String {
            if let reply { return reply }
            var text = "", next = 0
            for (index, piece) in pieces.sorted(by: { $0.key < $1.key }) {
                if index != next {
                    let came = pieces.lazy.filter { $0.key >= index }.map(\.value.at).min() ?? now
                    guard now.timeIntervalSince(came) > Self.lost else { break }
                }
                text += piece.text
                next = index + 1
            }
            return text
        }
        var words: String { text().trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    /// The most messages kept: the file has those before them.
    private static let mostSaid = 8

    func said(_ words: SessionHook.Words) {
        state.withLock { st in
            if words.thought != nil {
                st.thinking.add(words, after: st.saying.last?.message)
                return
            }
            if !st.saying.contains(where: { $0.message == words.message }) {
                st.thinking?.ends()
                // The answer's own words, heard after the turn's end: the message before them gets its own back.
                let text = words.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let reply = st.saying.last?.reply, text.isEmpty || reply.contains(text) {
                    st.saying[st.saying.count - 1].reply = nil
                }
                st.saying = st.saying.suffix(Self.mostSaid - 1) + [Saying(message: words.message)]
            }
            guard let index = st.saying.firstIndex(where: { $0.message == words.message }) else { return }
            st.saying[index].add(words)
        }
    }

    /// The turn is over, and this is its last message.
    func replied(_ reply: String?) {
        let reply = reply?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !reply.isEmpty { state.withLock { $0.saying.end(with: reply) } }
    }

    /// A new prompt: what was said before it is in the file.
    func saidAll() { state.withLock { ($0.saying, $0.thinking) = ([], nil) } }

    /// What it thinks, or thought last if nothing came between.
    var thinking: ConversationEvent.Thinking? {
        state.withLock { st in
            guard let thinking = st.thinking, !thinking.isDone else { return nil }
            let text = thinking.words.words
            guard !text.isEmpty else { return nil }
            let last = st.saying.lastIndex { $0.message == thinking.after }.map { $0 + 1 } ?? 0
            return .init(
                text: thinking.told(text), since: thinking.since, seconds: thinking.seconds,
                before: st.saying.count - last)
        }
    }

    /// The last messages since the prompt, oldest first.
    var saying: [String] { state.withLock { $0.saying.map { $0.text() } } }
    /// The same of any agent: read off its screen where no hook brings them.
    func words() throws -> [String] {
        DrawnWords.agents.contains(snapshot.agent ?? "") ? try said.texts(of: self) : saying
    }
}

extension LiveSession {
    /// A thought, in the pieces its hooks brought.
    struct Thinking {
        var words: Saying, since: Date
        var seconds: Double?
        /// The message shown last as it began.
        let after: String?
        /// A step came after it, and its file has it by then.
        var isDone = false
        /// Of a very long one its end while it comes, and once it is over its start, as its conversation has it.
        func told(_ text: String) -> String {
            let most = ConversationTurns.longestThought
            return String(seconds == nil ? text.suffix(most) : text.prefix(most))
        }

        mutating func ends(at now: Date = Date()) { seconds = seconds ?? now.timeIntervalSince(since) }
    }
}

extension LiveSession.Thinking? {
    /// A piece that comes once the thought is over belongs to it still, and doesn't open it again.
    mutating func add(_ words: SessionHook.Words, after: String?, at now: Date = Date()) {
        if self?.words.message != words.message {
            self = .init(words: .init(message: words.message), since: now, after: after)
        }
        self?.words.add(words, at: now)
        if words.thought == .over { self?.ends(at: now) }
    }
}

extension [LiveSession.Saying] {
    /// The turn ended with `reply`, which takes the place of the message shown last. That one may have broken off with
    /// the connection: Claude Code gets the answer in one piece then, and no hook tells of it. What the message has
    /// before `reply` stays by itself: Claude Code shows the texts of one message as one, and Qwen Code writes the next
    /// try on to the one before. A try that began as the answer does goes, because the file has those words once.
    mutating func end(with reply: String) {
        guard let last, !last.isWhole else { return }
        self[count - 1].reply = reply
        if last.words.hasSuffix(reply) {
            var before = last
            before.reply = String(last.words.dropLast(reply.count))
            insert(before, at: count - 1)
        }
        removeAll { $0.words != reply && reply.hasPrefix($0.words) }
    }
}

extension SessionHook {
    /// Keeps the words the agent shows, and pushes them to whoever watches the chat. True for a hook that brings only
    /// words: it says nothing of the turn, and many come, so none goes in the trail.
    func heardWords(_ ls: LiveSession, _ watches: Watches) -> Bool {
        // OpenCode's and Kilo's plugins name no hook, and say "working" as a turn starts.
        if hookName == "UserPromptSubmit" || hookName == nil && event == AgentStatus.working.rawValue { ls.saidAll() }
        guard event == HookEvent.saying.rawValue else { return false }
        if let words {
            ls.said(words)
            watches.touched(.init(topic: .conversation, key: id), tag: "\(words.message) \(words.index)")
        } else if let transcript {
            ls.transcriptPath = transcript   // pi and oh-my-pi say it as a turn begins: /new goes on in another
        }
        return true
    }
}
