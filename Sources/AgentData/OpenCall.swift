import Core
import Foundation

/// What an agent called and nothing came of yet, read from the end of its conversation in `url`, oldest first.
public enum OpenCall {
    /// The commands it runs now, or asks to run.
    public static func commands(in url: URL) -> [String] { sent(in: url).compactMap { $0["command"] as? String } }

    /// The questions it asks with a tool of its own for that, and what it says under each.
    public static func questions(in url: URL) -> [(question: SessionQuestion, about: String)] {
        let calls = sent(in: url).compactMap { $0["questions"] as? [[String: Any]] }
        return calls.joined().compactMap { one in
            ConversationTurns.question(one).map { ($0, one["description"] as? String ?? "") }
        }
    }

    /// What each of the calls was sent with.
    private static func sent(in url: URL) -> [[String: Any]] {
        guard let data = ChatLines.read(url, count: 1 << 20, slim: true)?.data else { return [] }
        var open: [(id: String, sent: [String: Any])] = []
        for line in JSONL.lines(data) {
            guard let message = JSONL.object(line)?["message"] as? [String: Any] else { continue }
            if let done = message["toolCallId"] as? String { open.removeAll { $0.id == done } }
            for call in message["content"] as? [[String: Any]] ?? [] {
                guard let id = call["id"] as? String, let sent = call["arguments"] as? [String: Any] else { continue }
                open.append((id, sent))
            }
        }
        return open.map(\.sent)
    }
}
