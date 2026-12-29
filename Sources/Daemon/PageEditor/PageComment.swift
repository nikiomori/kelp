import Core

/// A comment the user left in the page editor, as the agent that takes it reads it. The editor writes a text of its own
/// for agents that have its tools; Kelp's don't, and the page they change is the one on claude.ai, not the copy the
/// user looked at. So the message is made of the comment's parts: what it is on, the user's words, and its picture.
enum PageComment {
    /// The message for the comments in `source` (the editor's `WakeSource`), left on the page of `record`. nil when
    /// there is none, or when it isn't the user who wrote them.
    static func message(_ source: JSONValue?, _ record: ArtifactRecord) -> String? {
        guard let source, source["from"]?["kind"]?.string == "owner" else { return nil }
        let threads = (source["threads"]?.array ?? []).map { comment($0, on: $0["where"]?.string, $0["text"]?.string) }
        let requests = (source["requests"]?.array ?? []).map { request in
            let label = request["label"]?.string ?? "", named = "Comment: "
            return comment(
                request, on: label.hasPrefix(named) ? String(label.dropFirst(named.count)) : label,
                request["userText"]?.string ?? request["text"]?.string)
        }
        let all = (threads + requests).compactMap(\.self)
        guard !all.isEmpty else { return nil }
        let first = "Comments on “\(record.title)” (\(record.url ?? "")), left on Kelp's copy of the page:"
        let last =
            "Change the page on claude.ai with your artifact tools, and only what the comments ask for. The comments "
            + "aren't on claude.ai, so answer here in the chat."
        let list = all.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return ([first] + list + [last]).joined(separator: "\n\n")
    }

    private static func comment(_ part: JSONValue, on place: String?, _ words: String?) -> String? {
        guard let words, !words.isEmpty else { return nil }
        let on = place.flatMap { $0.isEmpty ? nil : "On “\($0)”: " } ?? ""
        return on + words + (part["picture"]?.string.map { " (picture: \($0))" } ?? "")
    }
}
