import Core
import Foundation

// A project's base branch here (`main`) stays where the last pull left it, while its remote branch (`origin/main`)
// moves with each fetch. New branches start from the newer of the two, and what a branch did is counted from where it
// left either one. The base itself is never moved, because it's usually checked out in the user's own folder.
extension Git {
    /// Where a new branch from `base` starts: `base`, or its remote branch when that only adds commits to it. A base
    /// with commits of its own stays the start. Limit: the remote branch is as new as the last fetch.
    public static func startPoint(_ base: String, cwd: String, remotes: Remotes) throws -> String {
        let (remote, track) = try remoteBranch(base, cwd: cwd, remotes: remotes)
        guard let remote, track.hasPrefix("behind ") else { return try rev(base) }
        return remote + "^0"   // the commit, not the branch: the new branch would follow it, and push there
    }

    /// Makes `branch` in a new worktree at `path`, from `base`'s `startPoint`.
    static func addBranch(_ branch: String, from base: String, at path: String, repo: String, remotes: Remotes) throws {
        let start = try startPoint(base, cwd: repo, remotes: remotes)
        try run(["worktree", "add", "-b", rev(branch), path, start], cwd: repo, remotes: remotes)
    }

    /// `base` and its remote branch, if it follows one.
    public static func baseRefs(_ base: String, cwd: String, remotes: Remotes) throws -> [String] {
        [try rev(base)] + [try remoteBranch(base, cwd: cwd, remotes: remotes).ref].compactMap { $0 }
    }

    /// The `git diff` arguments for what HEAD changed since it left `base` or its remote branch, whichever it left
    /// last.
    static func sinceBase(_ base: String, cwd: String, remotes: Remotes) throws -> [String] {
        let refs = try baseRefs(base, cwd: cwd, remotes: remotes)
        if refs.count > 1 {
            let left = try line(["merge-base", "HEAD"] + refs, cwd: cwd, ok: [0, 1], remotes: remotes)
            if !left.isEmpty { return [left, "HEAD"] }
        }
        return [refs[0] + "...HEAD"]
    }

    /// The commit where HEAD left `base` or its remote branch, whichever it left last; HEAD when there is none (no such
    /// branch, no history in common).
    public static func leftBase(_ base: String, cwd: String, remotes: Remotes) throws -> String {
        let refs = try baseRefs(base, cwd: cwd, remotes: remotes)
        let left = try line(["merge-base", "HEAD"] + refs, cwd: cwd, ok: [0, 1, 128], remotes: remotes)
        return left.isEmpty ? "HEAD" : left
    }

    /// The remote branch that the local branch `base` follows, and how the two differ ("behind 3", "ahead 1, behind 3",
    /// "" when even). nil when it follows none, one that was deleted, or another local branch.
    private static func remoteBranch(_ base: String, cwd: String, remotes: Remotes) throws -> (
        ref: String?, track: String
    ) {
        let out = try line(
            ["for-each-ref", "--format=%(upstream) %(upstream:track,nobracket)", "refs/heads/" + rev(base)], cwd: cwd,
            remotes: remotes)
        let parts = out.split(separator: " ", maxSplits: 1).map(String.init)
        let track = parts.count == 2 ? parts[1] : ""
        guard let ref = parts.first, ref.hasPrefix("refs/remotes/"), track != "gone" else { return (nil, "") }
        return (ref, track)
    }
}
