import Core
import Foundation

/// The lines an edit would change, from its call alone: what an agent asks to be allowed, before anything came of it.
enum AskedEdit {
    /// What the agents call the text an edit looks for, the text it puts there, and all of a file it writes.
    private static let before = ["old_string", "old_str", "oldString", "oldText", "TargetContent"]
    private static let after = ["new_string", "new_str", "newString", "newText", "ReplacementContent"]
    private static let whole = ["content", "contents", "file_text", "CodeContent"]
    /// Lines past which two versions are compared by their start and end only, which stays quick.
    private static let most = 2000

    /// Returns the lines, each with its "+", "-" or " ", and "..." between two places. `file` gives what a file holds
    /// now, "" for a new one and nil when that can't be told. nil for a call that isn't an edit of one file.
    static func lines(_ args: [String: Any], file: (String) -> String?) -> [String]? {
        func text(_ names: [String], in args: [String: Any]) -> String? {
            names.lazy.compactMap { args[$0] as? String }.first
        }
        if let patch = (args["input"] ?? args["patch"]) as? String { return lines(ofPatch: patch) }
        let edits = (args["edits"] ?? args["ReplacementChunks"]) as? [[String: Any]] ?? [args]
        let places = edits.compactMap { edit in
            text(after, in: edit).map { changed(from: text(before, in: edit) ?? "", to: $0) }
        }
        if !places.isEmpty { return Array(places.joined(separator: ["..."])) }
        guard let new = text(whole, in: args), let path = (args["file_path"] ?? args["path"]) as? String else {
            return nil
        }
        return file(path).map { changed(from: $0, to: new) }
    }

    static func lines(ofPatch patch: String) -> [String]? {
        guard patch.hasPrefix("*** Begin Patch"), ConversationTurns.files(ofPatch: patch).count == 1 else { return nil }
        let lines = patch.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("***") }
            .map { $0.hasPrefix("@@") ? "..." : String($0) }
        return Array(lines.drop { $0 == "..." })
    }

    private static func changed(from old: String, to new: String) -> [String] {
        let new = new.hasSuffix("\n") ? String(new.dropLast()) : new,
            old = old.hasSuffix("\n") ? String(old.dropLast()) : old
        let many = [old, new].reduce(0) { $0 + $1.utf8.count { $0 == 10 } } > most
        let lines =
            old.isEmpty || many ? GrokChat.changed(from: old, to: new) : ChatLines.numbered(from: old, to: new)
        return lines.map(WorkLog.unnumbered)
    }
}
