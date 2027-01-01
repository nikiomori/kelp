// A checkout and its remote branch: pull, fetch and push.
import Core
import Foundation

extension Git {
    public typealias Remote = GitRemoteOp.Step

    public static func remote(_ path: String, _ op: Remote, remotes: Remotes) throws {
        switch op {
        case .pull:
            // Diverged branches make git refuse until it's told how to reconcile them. When neither pull.rebase nor
            // pull.ff is set (the user's own answer), Kelp merges, which is the first of git's hints.
            let chosen = try ["pull.rebase", "pull.ff"].contains {
                !(try run(["config", "--get", $0], cwd: path, ok: [0, 1], remotes: remotes)).isEmpty
            }
            do {
                try run(["pull"] + (chosen ? [] : ["--no-rebase"]), cwd: path, remotes: remotes)
            } catch let error as GitError {
                // The branch it follows is gone there, as after a merged pull request. Git speaks of its configuration.
                guard let said = error.stderr, said.contains("no such ref was fetched"),
                    let branch = said.firstMatch(of: /'refs\/heads\/(.+)'/)?.1
                else { throw error }
                throw GitError.refused("“\(branch)” was deleted on the remote, so there is nothing to pull.")
            }
        case .fetch: try run(["fetch", "--all", "--prune"], cwd: path, remotes: remotes)
        case .push:
            let branch = try currentBranch(path, remotes: remotes)
            let hasUpstream = succeeds(["rev-parse", "--abbrev-ref", "@{upstream}"], cwd: path, remotes: remotes)
            if !hasUpstream, try run(["remote"], cwd: path, remotes: remotes).isEmpty {
                throw GitError.refused("No remote yet: publish it in Source Control, or gh repo create")
            }
            try run(hasUpstream ? ["push"] : ["push", "-u", "origin", branch], cwd: path, remotes: remotes)
        }
    }

    /// Whether the checkout's branch follows a remote branch.
    public static func hasUpstream(_ path: String, remotes: Remotes) -> Bool {
        succeeds(["rev-parse", "--abbrev-ref", "@{upstream}"], cwd: path, remotes: remotes)
    }

    /// Whether a push would send anything: commits its remote branch lacks, or, with none yet, commits beyond `base`.
    public static func hasWorkToPush(_ path: String, base: String, remotes: Remotes) throws -> Bool {
        let sent =
            hasUpstream(path, remotes: remotes) ? ["@{upstream}"] : try baseRefs(base, cwd: path, remotes: remotes)
        return try line(["rev-list", "--count", "HEAD", "--not"] + sent, cwd: path, remotes: remotes) != "0"
    }
}
