import Core
import Foundation

extension Git {
    /// A commit to put together with others (`join`), and the message of its merge.
    public struct Joining: Sendable {
        public var number: Int, commit: String, message: String
        public init(number: Int, commit: String, message: String) {
            (self.number, self.commit, self.message) = (number, commit, message)
        }
    }
    public struct Joined: Sendable, Equatable {
        /// The commit that holds the base and all that was taken.
        public var head: String
        public var taken: [Int] = [], left: [Left] = []
        /// One that stayed out, and the first one taken whose lines it changes too. `clash` is nil when no single one
        /// is to blame: it conflicts with the base, or with several together.
        public struct Left: Sendable, Equatable {
            public var number: Int, clash: Int?
            public init(number: Int, clash: Int?) { (self.number, self.clash) = (number, clash) }
        }
    }

    /// Merges commits onto `base` one after another, each with a merge commit, and leaves out those that conflict. It
    /// works in git's object store alone, so no folder is checked out, made or changed.
    /// Limit: the merges aren't signed. Where GitHub demands signed commits it holds their pull request back.
    public static func join(
        _ parts: [Joining], onto base: String, in repo: String, remotes: Remotes
    ) throws -> Joined {
        // One that isn't here is an error: `merge-tree` exits 1 for it too, as for a conflict.
        try run(["rev-list", "--no-walk", "--quiet", base] + parts.map(\.commit), cwd: repo, remotes: remotes)
        var joined = Joined(head: base), taken: [Joining] = []
        for part in parts {
            if let tree = try mergedTree(joined.head, part.commit, in: repo, remotes: remotes) {
                joined.head = try line(
                    ["commit-tree", tree, "-p", joined.head, "-p", part.commit, "-m", part.message], cwd: repo,
                    remotes: remotes)
                taken.append(part)
            } else {
                let clash = try taken.first {
                    try mergedTree($0.commit, part.commit, in: repo, remotes: remotes) == nil
                }
                joined.left.append(.init(number: part.number, clash: clash?.number))
            }
        }
        joined.taken = taken.map(\.number)
        return joined
    }

    /// The files two commits merge into, or nil when they conflict (`git merge-tree` exits 1).
    private static func mergedTree(_ ours: String, _ theirs: String, in repo: String, remotes: Remotes) throws
        -> String?
    {
        do {
            return try line(["merge-tree", "--write-tree", "--no-messages", ours, theirs], cwd: repo, remotes: remotes)
        } catch GitError.failed(_, 1, _) { return nil }
    }
}
