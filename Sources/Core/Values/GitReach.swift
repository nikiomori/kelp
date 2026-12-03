// What the commit graph's branches reach: which commits are only on this Mac, which a pull would bring.

extension Git {
    /// Returns the commits that no remote branch has. Topological order lists a commit before its ancestors, so one
    /// pass down from the tips of the remote branches marks everything they reach, and whatever is left is local only.
    /// With no remotes, nothing is marked.
    public static func unpushed(_ commits: [GraphCommit], remotes: Set<String>) -> Set<String> {
        guard !remotes.isEmpty else { return [] }
        var pushed = Set<String>(), out = Set<String>()
        for commit in commits {
            if pushed.contains(commit.hash) || commit.refs.contains(where: remotes.contains) {
                pushed.formUnion(commit.parents)
            } else {
                out.insert(commit.hash)
            }
        }
        return out
    }

    /// Splits the commits that HEAD doesn't reach by where they stand to it: `incoming`, what a pull would bring (the
    /// `upstream` branch has them), and `elsewhere`, other branches' commits that neither a pull nor a push moves.
    /// `head` is HEAD's hash or the start of it. One pass down, as `unpushed` does, from the two tips. With HEAD
    /// past the commits read, nothing is marked, because every commit would read as another branch's.
    public static func places(_ commits: [GraphCommit], head: String, upstream: String?) -> (
        incoming: Set<String>, elsewhere: Set<String>
    ) {
        guard !head.isEmpty, commits.contains(where: { $0.hash.hasPrefix(head) }) else { return ([], []) }
        var fromHead = Set<String>(), fromUpstream = Set<String>(), incoming = Set<String>(), elsewhere = Set<String>()
        for commit in commits {
            let inHead = commit.hash.hasPrefix(head) || fromHead.contains(commit.hash)
            let inUpstream = upstream.map(commit.refs.contains) == true || fromUpstream.contains(commit.hash)
            if inHead { fromHead.formUnion(commit.parents) }
            if inUpstream { fromUpstream.formUnion(commit.parents) }
            if inHead { continue }
            if inUpstream { incoming.insert(commit.hash) } else { elsewhere.insert(commit.hash) }
        }
        return (incoming, elsewhere)
    }
}
