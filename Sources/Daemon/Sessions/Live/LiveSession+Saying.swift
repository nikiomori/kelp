import Agents
import Core
import Foundation

/// The agent's words as it shows them, for the chat view, until its conversation's file has them.
extension LiveSession {
    /// One message, in the pieces its hooks brought. They may come out of order, as the agent waits for none of them.
    struct Saying {
        let message: String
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
    }
    /// The most messages kept: the file has those before them.
    private static let mostSaid = 8

    func said(_ words: SessionHook.Words) {
        state.withLock { st in
            if !st.saying.contains(where: { $0.message == words.message }) {
                st.saying = st.saying.suffix(Self.mostSaid - 1) + [Saying(message: words.message)]
            }
            guard let index = st.saying.firstIndex(where: { $0.message == words.message }) else { return }
            st.saying[index].add(words)
        }
    }

    /// A new prompt: what was said before it is in the file.
    func saidAll() { state.withLock { $0.saying = [] } }

    /// The last messages since the prompt, oldest first.
    var saying: [String] { state.withLock { $0.saying.map { $0.text() } } }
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
