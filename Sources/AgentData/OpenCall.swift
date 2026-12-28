import Foundation

/// The commands an agent called and nothing came of yet: what it runs now, or asks to run.
public enum OpenCall {
    /// Reads them from the end of the conversation in `url`, oldest first.
    public static func commands(in url: URL) -> [String] {
        guard let data = ChatLines.read(url, count: 1 << 20, slim: true)?.data else { return [] }
        var open: [(id: String, command: String)] = []
        for line in JSONL.lines(data) {
            guard let message = JSONL.object(line)?["message"] as? [String: Any] else { continue }
            if let done = message["toolCallId"] as? String { open.removeAll { $0.id == done } }
            for call in message["content"] as? [[String: Any]] ?? [] {
                guard let id = call["id"] as? String, let args = call["arguments"] as? [String: Any],
                    let command = args["command"] as? String
                else { continue }
                open.append((id, command))
            }
        }
        return open.map(\.command)
    }
}
