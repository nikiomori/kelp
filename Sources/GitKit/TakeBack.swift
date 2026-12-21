import Core
import Foundation

// How an Undo moves HEAD back and drops a branch: only while each is still where the undone step left it, so a commit
// that lands at that moment (an agent's, a terminal's) isn't dropped with it.
extension Git {
    /// Refuses to undo `commit` once a branch of a remote has it, or a commit made on top of it.
    public static func refusePushed(_ commit: String, in path: String, remotes: Remotes) throws {
        guard try line(["branch", "-r", "--contains", commit], cwd: path, remotes: remotes).isEmpty else {
            throw GitError.refused("It was pushed since; nothing was undone.")
        }
    }

    /// Takes HEAD, and the branch it is on, from commit `after` back to `before`. With `staged`, what the commits
    /// changed is staged; without, it goes, and changes not committed stay (git refuses when one of them is in a file
    /// the commits changed). Both commits are full hashes. When HEAD isn't at `after`, nothing is undone.
    public static func takeBack(
        _ path: String, from after: String, to before: String, staged: Bool, remotes: Remotes
    ) throws {
        let moved = GitError.refused("Other commits came since; nothing was undone.")
        if staged {
            // `reset --soft` to where HEAD is moves nothing, but refuses in the middle of a merge. The move itself is
            // `update-ref`'s, which git makes only while the ref is still at `after`.
            try run(["reset", "-q", "--soft", "HEAD"], cwd: path, remotes: remotes)
            do {
                try run(
                    ["update-ref", "-m", "reset: moving to \(before)", "HEAD", before, after], cwd: path,
                    remotes: remotes)
            } catch {
                throw try head(path, remotes: remotes) == after ? error : moved
            }
            return
        }
        guard try head(path, remotes: remotes) == after else { throw moved }
        try run(["reset", "-q", "--keep", before], cwd: path, remotes: remotes)
        // Limit: `reset --keep` can't be told which commit to expect. It keeps the one it left in ORIG_HEAD, so a
        // commit that landed since the check is put back; one that lands while that runs is left in the reflog only.
        guard let left = try resolve("ORIG_HEAD", cwd: path, remotes: remotes), left != after else { return }
        try run(["reset", "-q", "--keep", left], cwd: path, remotes: remotes)
        throw moved
    }

    /// Deletes branch `name` as `git branch -D` does, its settings too, but only while its tip is still `tip` (a full
    /// hash). A branch checked out in another worktree is refused in git's own words.
    public static func deleteBranch(_ name: String, at tip: String, in path: String, remotes: Remotes) throws {
        let ref = "refs/heads/" + name
        let there = try line(["for-each-ref", "--format=%(worktreepath)", ref], cwd: path, remotes: remotes)
        guard there.isEmpty else {
            try run(["branch", "-q", "-d", name], cwd: path, remotes: remotes)
            return
        }
        try run(["update-ref", "-d", ref, tip], cwd: path, remotes: remotes)
        // 128: the branch had no settings.
        try run(["config", "--remove-section", "branch." + name], cwd: path, ok: [0, 128], remotes: remotes)
    }
}
