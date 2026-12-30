import Foundation

/// The words a task's agent gives with `kelp tree draft` and `kelp tree prove`. The `kelp` on this Mac and kelpd, for
/// the `kelp` on a host (`HostBrowser`), read them the same way. `path` makes a path as typed whole.
public enum TreeFlags {
    /// The draft that the flags describe: its pictures belong to the options and then to the views, in their order. One
    /// picture alone is the draft itself.
    public static func draft(_ words: [String], path: (String) -> String) throws -> TreeDraft {
        var words = words
        guard let first = words.first, !first.hasPrefix("-") else {
            throw BrowserWords.Wrong("tree draft: what to look at required")
        }
        words.removeFirst()
        // "At the top: people look there first" is the option and why.
        let options = words.takeAll(after: "--option").map { option in
            let parts = option.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return TreeDraft.Option(name: parts.first ?? "", why: parts.count > 1 ? parts[1] : nil)
        }
        var views = words.takeAll(after: "--view").map { TreeDraft.Option(name: $0) }
        let pictures = words.takeAll(after: "--picture").map(path)
        if options.isEmpty, views.isEmpty, pictures.count == 1 { views = [.init(name: "")] }
        guard pictures.isEmpty || pictures.count == options.count + views.count else {
            throw BrowserWords.Wrong(
                "tree draft: a --picture for each --option and then for each --view, in the same order")
        }
        var shown = options + views
        for (at, picture) in pictures.enumerated() { shown[at].picture = picture }
        return TreeDraft(
            words: first, options: Array(shown.prefix(options.count)), views: Array(shown.dropFirst(options.count)),
            parts: words.takeAll(after: "--part").map { .init(name: $0, isOn: true) }
                + words.takeAll(after: "--part-off").map { .init(name: $0, isOn: false) },
            page: words.take(after: "--page").map(path))
    }

    /// The pictures and the video of what was built.
    public static func proof(_ words: [String], path: (String) -> String) -> TreeProof {
        var words = words
        return TreeProof(
            before: words.take(after: "--before").map(path), after: words.take(after: "--after").map(path),
            video: words.take(after: "--video").map(path))
    }
}

extension TreeMain.Result {
    /// What `kelp tree main` prints once the work is in, or when it can't go on. nil while there is a commit to test.
    public var words: String? {
        guard let commit else {
            return "\(base) changed the same lines. Resolve \(conflicts.joined(separator: ", ")), commit, and run this "
                + "again."
        }
        return isIn ? "It is in \(base) and pushed: \(commit.prefix(10))" : nil
    }
}
