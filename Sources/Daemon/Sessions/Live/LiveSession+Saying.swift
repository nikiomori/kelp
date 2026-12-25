import Agents
import Core

/// The agent's words as it shows them, for the chat view, until its conversation's file has them.
extension LiveSession {
    /// One message, in the pieces its hooks brought. They may come out of order, as the agent waits for none of them.
    struct Saying {
        let message: String
        private var pieces: [Int: String] = [:]

        init(message: String) { self.message = message }
        mutating func add(_ words: SessionHook.Words) { pieces[words.index] = words.text }
        /// As far as no piece is missing.
        var text: String { (0..<pieces.count).lazy.map { pieces[$0] }.prefix { $0 != nil }.compactMap { $0 }.joined() }
    }

    func said(_ words: SessionHook.Words) {
        state.withLock { st in
            var saying = st.saying.flatMap { $0.message == words.message ? $0 : nil } ?? Saying(message: words.message)
            saying.add(words)
            st.saying = saying
        }
    }

    /// A new prompt: what was said before it is in the file.
    func saidAll() { state.withLock { $0.saying = nil } }

    var saying: String? { state.withLock { $0.saying?.text } }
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
        }
        return true
    }
}
