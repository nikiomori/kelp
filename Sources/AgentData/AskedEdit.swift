import Core
import Foundation

/// The lines an edit would change, from its call alone: what an agent asks to be allowed, before anything came of it.
enum AskedEdit {
    /// What the agents call the text an edit looks for, the text it puts there, and all of a file it writes.
    private static let before = ["old_string", "old_str", "oldString", "oldText", "TargetContent", "find"]
    private static let after = ["new_string", "new_str", "newString", "newText", "ReplacementContent", "replace"]
    private static let whole = ["content", "contents", "file_text", "CodeContent"]
    /// Lines past which two versions are compared by their start and end only, which stays quick.
    private static let most = 2000

    /// Returns the lines, each with its "+", "-" or " ", and "..." between two places. `file` gives what a file holds
    /// now, "" for a new one and nil when that can't be told. nil for a call that isn't an edit of one file.
    static func lines(_ args: [String: Any], file: (String) -> String?) -> [String]? {
        func text(_ names: [String], in args: [String: Any]) -> String? {
            names.lazy.compactMap { args[$0] as? String }.first
        }
        if let patch = (args["input"] ?? args["patch"]) as? String {
            return patch.hasPrefix("@@:open ") ? lines(ofScript: patch) : lines(ofPatch: patch)
        }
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

    /// oh-my-pi's own edits: under "@@:find" the old lines, then what is done to them.
    private static func lines(ofScript script: String) -> [String]? {
        guard ConversationTurns.files(ofPatch: script).count == 1 else { return nil }
        var places: [[String]] = [], old = "", action = "", rows: [String] = []
        func place() {
            let text = rows.joined(separator: "\n")
            switch action {
            case "@@:find": old = text
            case "@@:rep", "@@:repn": places.append(changed(from: old, to: text))
            case "@@:before": places.append(changed(from: old, to: text + "\n" + old))
            case "@@:after": places.append(changed(from: old, to: old + "\n" + text))
            default: break
            }
        }
        for row in script.split(separator: "\n", omittingEmptySubsequences: false) {
            if row.hasPrefix("@@:") {
                place()
                (action, rows) = (String(row).trimmingCharacters(in: .whitespacesAndNewlines), [])
            } else {
                // A line that looks like a header has a backslash before it.
                let isEscaped = row.hasPrefix("\\") && row.drop { $0 == "\\" }.hasPrefix("@@:")
                rows.append(String(isEscaped ? row.dropFirst() : row))
            }
        }
        place()
        return places.isEmpty ? nil : Array(places.joined(separator: ["..."]))
    }

    private static func changed(from old: String, to new: String) -> [String] {
        numbered(from: old, to: new).map(WorkLog.unnumbered)
    }

    /// The same with the lines' numbers, as pi has them.
    static func numbered(from old: String, to new: String) -> [String] {
        let new = new.hasSuffix("\n") ? String(new.dropLast()) : new,
            old = old.hasSuffix("\n") ? String(old.dropLast()) : old
        let many = [old, new].reduce(0) { $0 + $1.utf8.count { $0 == 10 } } > most
        return old.isEmpty || many ? GrokChat.changed(from: old, to: new) : ChatLines.numbered(from: old, to: new)
    }
}
