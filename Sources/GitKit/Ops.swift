import Core
import Foundation

extension Git {
    public static func stage(_ path: String, files: [String], remotes: Remotes) throws {
        try run(["add", "--"] + literal(files), cwd: path, remotes: remotes)
    }
    public static func unstage(_ path: String, files: [String], remotes: Remotes) throws {
        try run(["reset", "-q", "HEAD", "--"] + literal(files), cwd: path, remotes: remotes)
    }

    /// Stage (or unstage, `reverse`) a single hunk of `diff` via `git apply --cached`.
    public static func applyHunk(_ path: String, diff: FileDiff, hunk: Int, reverse: Bool, remotes: Remotes)
        throws
    {
        try runData(
            ["apply", "--cached", "--recount", "--unidiff-zero"] + (reverse ? ["-R"] : []) + ["-"], cwd: path,
            stdin: diff.patch(hunk: hunk), remotes: remotes)
    }

    /// Throws away one unstaged hunk of `diff` by applying its reverse to the files, like `git restore -p` does for the
    /// working tree.
    public static func discardHunk(_ path: String, diff: FileDiff, hunk: Int, remotes: Remotes) throws {
        try runData(
            ["apply", "--recount", "--unidiff-zero", "-R", "-"], cwd: path, stdin: diff.patch(hunk: hunk),
            remotes: remotes)
    }

    /// Commits and returns the new commit's short hash. With `all`, every change goes in, new files too (what "Commit N
    /// Files" counts), not just what's staged. That is refused while conflicts are unresolved, because staging them
    /// would commit the conflict markers.
    @discardableResult
    public static func commit(
        _ path: String, message: String, all: Bool = false, amend: Bool = false, remotes: Remotes
    ) throws -> String {
        if all {
            if try status(path, remotes: remotes).contains(where: \.conflicted) {
                throw GitError.refused("Resolve the merge conflicts before committing.")
            }
            try run(["add", "-A"], cwd: path, remotes: remotes)
        }
        try run(["commit", "-q"] + (amend ? ["--amend"] : []) + ["-m", message], cwd: path, remotes: remotes)
        return try line(["rev-parse", "--short", "HEAD"], cwd: path, remotes: remotes)
    }

    /// Commits exactly `files` as they are on disk (`git commit --only`): new ones are added, deletions go in,
    /// and whatever else is staged stays staged for a later commit.
    @discardableResult
    public static func commit(_ path: String, files: [String], message: String, remotes: Remotes) throws -> String {
        guard !files.isEmpty else { throw GitError.refused("A commit needs at least one file.") }
        let paths = literal(files)
        do {
            try run(["add", "-A", "--"] + paths, cwd: path, remotes: remotes)
        } catch {
            // A deletion already staged matches nothing, on disk or in the index, and fails the whole add, so the files
            // are added one by one.
            for one in paths { try run(["add", "-A", "--", one], cwd: path, ok: [0, 128], remotes: remotes) }
        }
        try run(["commit", "-q", "-m", message, "--"] + paths, cwd: path, remotes: remotes)
        return try line(["rev-parse", "--short", "HEAD"], cwd: path, remotes: remotes)
    }

    /// Undoes the last `count` commits and leaves their changes staged. It is refused once HEAD isn't `head` any more
    /// (another commit came since, or a branch switch), so the undo never takes someone else's commit with it, and once
    /// any of them was pushed.
    public static func undoCommits(_ path: String, head: String, count: Int, remotes: Remotes) throws {
        let now = try line(["rev-parse", "HEAD"], cwd: path, remotes: remotes)
        guard count > 0, !head.isEmpty, now.hasPrefix(head) else {
            throw GitError.refused("Other commits came since; nothing was undone.")
        }
        try refusePushed("\(now)~\(count - 1)", in: path, remotes: remotes)   // the oldest: a remote with any has it
        let before = try line(["rev-parse", "\(now)~\(count)"], cwd: path, remotes: remotes)
        try takeBack(path, from: now, to: before, staged: true, remotes: remotes)
    }

    /// What the graph's commit menu does to `commit` (`GitCommitAct.Kind`). Check out and branch leave the changes on
    /// disk as git does, and git refuses when they would be lost. A cherry-pick of a commit the branch already has is
    /// refused. A merge commit is picked or reverted against its first parent. When a cherry-pick or revert stops on
    /// conflicts, it stays under way, so its files show as Merge Changes, and the error names them.
    public static func act(
        _ op: GitCommitAct.Kind, on commit: String, branch: String?, in path: String, remotes: Remotes
    ) throws {
        let commit = try rev(commit)
        switch op {
        case .checkout: try run(["switch", "-q", "--detach", commit], cwd: path, remotes: remotes)
        case .branch:
            guard let branch, !branch.isEmpty, !branch.hasPrefix("-") else {
                throw GitError.refused("“\(branch ?? "")” isn't a branch name.")
            }
            try run(["switch", "-q", "-c", branch, commit], cwd: path, remotes: remotes)
        case .cherryPick, .revert:
            let has = { succeeds(["merge-base", "--is-ancestor", commit, "HEAD"], cwd: path, remotes: remotes) }
            if op == .cherryPick, has() {
                throw GitError.refused("The current branch already has this commit.")
            }
            let parents =
                try line(["rev-list", "--parents", "-n", "1", commit], cwd: path, remotes: remotes)
                .split(separator: " ").count - 1
            let args = op == .revert ? ["revert", "--no-edit"] : ["cherry-pick"]
            do {
                try run(args + (parents > 1 ? ["-m", "1"] : []) + [commit], cwd: path, remotes: remotes)
            } catch {
                let conflicts = try status(path, remotes: remotes).filter(\.conflicted).map(\.path)
                if conflicts.isEmpty { throw error }
                throw GitError.refused(
                    "Conflicts in \(conflicts.joined(separator: ", ")): resolve them under Merge Changes, then commit.")
            }
        }
    }

    public struct MergeResult: Sendable, Equatable {
        public var merged: Bool
        public var conflicts: [String]
    }

    /// Whether a merge is under way in this checkout (MERGE_HEAD exists). Its conflicts and resolutions are the user's.
    /// Each read of a folder's git asks it, so where the checkout is on this Mac its git folder says it, no git run.
    public static func isMerging(_ path: String, remotes: Remotes) -> Bool {
        if let gitDir = gitDir(path) { return FileManager.default.fileExists(atPath: gitDir.path + "/MERGE_HEAD") }
        return succeeds(["rev-parse", "-q", "--verify", "MERGE_HEAD"], cwd: path, remotes: remotes)
    }

    /// Merge `branch` into the branch checked out in `target` (usually the main checkout). Aborts on conflict
    /// unless `keepConflicts`, so the caller can show them and hand them to an agent.
    /// `onto` is the branch that `target` must have checked out (the base). Any other branch is refused rather than
    /// merged into.
    public static func merge(
        branch: String, into target: String, onto: String? = nil, keepConflicts: Bool = false,
        remotes: Remotes
    ) throws -> MergeResult {
        if let onto {
            let here = try currentBranch(target, remotes: remotes)
            guard here == onto else {
                throw GitError.refused("The main checkout is on \(here), not \(onto): switch it back to \(onto) first")
            }
            guard branch != onto else {
                throw GitError.refused("\(branch) is the branch being merged into")
            }
        }
        // Only a merge started here is ever aborted here, so a merge the user had under way is refused and left
        // untouched.
        guard !isMerging(target, remotes: remotes) else {
            throw GitError.refused("A merge is already in progress in \(target)")
        }
        do {
            try run(["merge", "--no-edit", rev(branch)], cwd: target, remotes: remotes)
            return MergeResult(merged: true, conflicts: [])
        } catch {
            let conflicts = try status(target, remotes: remotes).filter(\.conflicted).map(\.path)
            if conflicts.isEmpty { throw error }
            if !keepConflicts { try run(["merge", "--abort"], cwd: target, remotes: remotes) }
            return MergeResult(merged: false, conflicts: conflicts)
        }
    }

    public static func log(_ path: String, base: String? = nil, limit: Int = 50, remotes: Remotes) throws -> [(
        hash: String, subject: String
    )] {
        let range = try base.map { ["HEAD", "--not"] + (try baseRefs($0, cwd: path, remotes: remotes)) } ?? []
        return try run(["log", "--format=%h%x09%s", "-n\(limit)"] + range, cwd: path, remotes: remotes)
            .split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t", maxSplits: 1)
                return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
            }
    }
}
