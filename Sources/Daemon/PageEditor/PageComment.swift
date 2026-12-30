import Core
import Foundation

/// What the editor says was left on a page. It writes a text of its own for agents that have its tools; Kelp's don't,
/// and the page they change is the one on claude.ai, not the copy the user looked at. So the agent is told of the
/// parts: what a comment is on, its words, and its picture.
extension PageNews {
    /// `record` may come with a cloned project: its name goes as one line, and its address only as one of claude.ai.
    init(
        _ record: ArtifactRecord, comments: [PageComment] = [], changes: [PageChange] = [], newer: Bool = false,
        isBehind: Bool = false
    ) {
        let address = record.url?.prefixMatch(of: /https:\/\/claude\.ai\/[\w\/-]+/)
        self.init(
            title: record.title.visible.plainLine, url: address.map { String($0.output) } ?? "", comments: comments,
            changes: changes, newer: newer, isBehind: isBehind)
    }

    /// The comments in `source` (the editor's `WakeSource`), each with the number of its thread on the page. None when
    /// it isn't the user who left them. Of most comments it only says which of the `threads` it is; a number
    /// that none of them has is nobody's.
    static func comments(
        in source: JSONValue?, threads known: [Int: JSONValue]
    ) -> [(comment: PageComment, thread: Int?)] {
        guard let source, source["from"]?["kind"]?.string == "owner" else { return [] }
        func read(_ part: JSONValue, _ place: String?, _ words: String?) -> (comment: PageComment, thread: Int?)? {
            guard let words = words?.visible, !words.isEmpty else { return nil }
            let thread = part["n"]?.int.flatMap { known[$0] == nil ? nil : $0 }
            return (
                PageComment(
                    id: UUID().uuidString, words: words, place: (place ?? "").visible.plainLine,
                    picture: part["picture"]?.string, isOnPage: thread != nil), thread
            )
        }
        let threads = (source["threads"]?.array ?? []).map { read($0, $0["where"]?.string, $0["text"]?.string) }
        let requests = (source["requests"]?.array ?? []).map { request in
            let label = request["label"]?.string ?? "", named = "Comment: "
            return read(
                request, label.hasPrefix(named) ? String(label.dropFirst(named.count)) : label,
                request["userText"]?.string
                    ?? request["n"]?.int.flatMap { known[$0]?.newestOfTheirs?["text"]?.string }
                    ?? request["text"]?.string)
        }
        return (threads + requests).compactMap(\.self)
    }
}

extension PageEditorCopy {
    /// The comment threads on the page by their numbers, from the editor's own file; nil when it can't be read.
    func threads() -> [Int: JSONValue]? {
        guard let data = Artifacts.small(page.appendingPathComponent("comments.json").path),
            let all = Log.rpc.attempt(
                "reading a page's comments", { try JSONDecoder().decode(JSONValue.self, from: data) })
        else { return nil }
        return (all["threads"]?.array ?? []).reduce(into: [:]) { found, thread in
            if let number = thread["n"]?.int { found[number] = thread }
        }
    }
}

extension JSONValue {
    /// Of a thread's messages the user's newest.
    var newestOfTheirs: JSONValue? {
        self["messages"]?.array?.last { $0["author"]?["kind"]?.string != "agent" }
    }
}
