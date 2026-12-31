import Core
import Foundation

/// How far a branch got on its way into its base (`Git.land`).
public enum Landing: Sendable, Equatable {
    /// This commit holds the branch and the base as it is now. It goes in once it is tested.
    case untested(String)
    /// The base changed the same lines. The merge is open in the branch's folder.
    case conflicts([String])
    /// It is in the base on origin.
    case landed(String)
}

extension Git {
    /// Puts the branch checked out at `path` into `base` on origin. What `base` got since is merged into the branch
    /// first, and only a commit that was `tested` with it is pushed. The push goes from that commit, so a `base`
    /// checked out in the user's own folder stays where it is.
    public static func land(_ path: String, into base: String, tested: String?, remotes: Remotes) throws -> Landing {
        guard !isMerging(path, remotes: remotes) else {
            throw GitError.refused("A merge is open here: resolve it and commit.")
        }
        guard try !isDirty(path, remotes: remotes) else {
            throw GitError.refused("There are changes here in no commit: commit them, or remove what isn't yours.")
        }
        let quiet = try quietEnv(path, remotes: remotes), theirs = "refs/remotes/origin/" + (try rev(base))
        var refused: Error?
        for _ in 0..<2 {   // a push that is refused may only have been late, so the base is read once more
            try runData(
                ["fetch", "--quiet", "origin", "+refs/heads/\(base):\(theirs)"], cwd: path, env: quiet,
                timeLimit: quietTimeLimit, remotes: remotes)
            guard try line(["rev-list", "--count", "\(theirs)..HEAD"], cwd: path, remotes: remotes) != "0" else {
                throw GitError.refused("There is nothing here that \(base) doesn't have: commit your work first.")
            }
            if !succeeds(["merge-base", "--is-ancestor", theirs, "HEAD"], cwd: path, remotes: remotes) {
                let taken = try merge(branch: "origin/" + base, into: path, keepConflicts: true, remotes: remotes)
                guard taken.merged else { return .conflicts(taken.conflicts) }
            }
            let head = try line(["rev-parse", "HEAD"], cwd: path, remotes: remotes)
            guard head == tested else { return .untested(head) }
            do {
                try run(
                    ["push", "--quiet", "origin", "\(head):refs/heads/\(base)"], cwd: path, env: quiet,
                    remotes: remotes)
                return .landed(head)
            } catch { refused = error }
        }
        throw refused ?? GitError.refused("\(base) didn't take it.")
    }
}
