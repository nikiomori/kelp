import Core
import Foundation

extension Git {
    /// What branches are counted against: `base` on its remote when it has one there ("origin/main"), since a local
    /// main is often behind; else `base` itself.
    public static func comparedBase(_ path: String, base: String, remotes: Remotes) throws -> String {
        let upstream = try line(
            ["rev-parse", "--abbrev-ref", "--verify", "--quiet", try rev(base) + "@{upstream}"], cwd: path,
            ok: [0, 1, 128], remotes: remotes)
        return upstream.isEmpty ? base : upstream
    }

    /// Every local branch, newest first, with its commits not in `base` and `base`'s not in it, from one
    /// for-each-ref.
    public static func branchList(_ path: String, base: String, remotes: Remotes) throws -> [BranchRow] {
        let against = try comparedBase(path, base: base, remotes: remotes)
        let fields = [
            "%(refname:short)", "%(upstream:short)", "%(upstream:track,nobracket)", "%(worktreepath)",
            "%(committerdate:unix)", "%(contents:subject)"
        ]
        func read(_ counted: Bool) throws -> String {
            let format = (fields + (counted ? ["%(ahead-behind:\(against))"] : [])).joined(separator: "%00")
            return try run(
                ["for-each-ref", "--sort=-committerdate", "--format=" + format, "refs/heads"], cwd: path,
                remotes: remotes)
        }
        // Limit: a git older than 2.41 (on a remote host) has no ahead-behind; each branch is counted by itself.
        let out: String, together: Bool
        do {
            (out, together) = (try read(true), true)
        } catch is GitError {
            (out, together) = (try read(false), false)
        }
        return try out.split(separator: "\n").compactMap { line -> BranchRow? in
            let part = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard part.count >= fields.count, isRevision(part[0]) else { return nil }
            var ahead = 0, behind = 0
            if together, part.count > fields.count {
                let numbers = part[fields.count].split(separator: " ").compactMap { Int($0) }
                if numbers.count == 2 { (ahead, behind) = (numbers[0], numbers[1]) }
            } else {
                let numbers = try self.line(
                    ["rev-list", "--left-right", "--count", "\(part[0])...\(against)"], cwd: path, remotes: remotes
                )
                .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
                if numbers.count == 2 { (ahead, behind) = (numbers[0], numbers[1]) }
            }
            return BranchRow(
                name: part[0], ahead: ahead, behind: behind, upstream: part[1].isEmpty ? nil : part[1],
                gone: part[2] == "gone" ? true : nil, worktree: part[3].isEmpty ? nil : part[3],
                date: Double(part[4]) ?? 0, subject: part[5])
        }
    }

    /// The commits of `branch` that `base` doesn't have, newest first, at most `limit`.
    public static func branchCommits(
        _ path: String, branch: String, base: String, limit: Int, remotes: Remotes
    ) throws -> [GraphCommit] {
        let against = try comparedBase(path, base: base, remotes: remotes)
        return try log(["-n\(limit)", "\(try rev(against))..\(try rev(branch))"], in: path, remotes: remotes)
    }
}
