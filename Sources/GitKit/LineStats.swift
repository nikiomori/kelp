import Core
import Foundation
import os

extension Git {
    /// Counts the lines added and removed in the working tree. `untracked` holds the new files that a status just
    /// listed (`git status -uall`'s "?" entries), so they aren't listed again.
    public static func lineStats(_ cwd: String, untracked: [String]? = nil, remotes: Remotes) throws -> LineStats {
        // Before the first commit there's no HEAD, so the staged files are all there is.
        let tracked = try (try? numstat("HEAD", cwd, remotes)) ?? numstat("--cached", cwd, remotes)
        return try tracked.adding(newFiles(cwd, untracked: untracked, remotes: remotes))
    }

    /// Counts the lines of the staged changes, and of the changes not staged yet with the new files (`untracked`, as
    /// `lineStats` takes it), each as its section in Source Control lists them. A conflicted file is in neither.
    public static func sectionStats(
        _ cwd: String, untracked: [String]? = nil, remotes: Remotes
    ) throws -> (staged: LineStats, unstaged: LineStats) {
        let staged = try numstat("--cached", cwd, remotes), unstaged = try numstat(nil, cwd, remotes)
        return (staged, try unstaged.adding(newFiles(cwd, untracked: untracked, remotes: remotes)))
    }

    /// What `git diff` counts against `base` (HEAD, or the index with nil), or in the index with "--cached".
    private static func numstat(_ base: String?, _ cwd: String, _ remotes: Remotes) throws -> LineStats {
        let out = try run(
            ["diff"] + (base.map { [$0] } ?? []) + ["--numstat", "--no-renames", "-z"], cwd: cwd, remotes: remotes)
        var files: [String: (added: Int, removed: Int)?] = [:]
        for line in out.nulFields() {
            let fields = line.split(separator: "\t", maxSplits: 2)
            // A count of "-" means a binary file.
            guard fields.count == 3, let added = Int(fields[0]), let removed = Int(fields[1]) else { continue }
            // Against the index a conflicted file comes twice, as unmerged and against this branch's side.
            files[String(fields[2])] = files.keys.contains(String(fields[2])) ? .some(nil) : (added, removed)
        }
        var stats = LineStats()
        for case (let path, let lines?) in files {
            let kind = LineStats.kind(path)
            stats.added[kind, default: 0] += lines.added
            stats.removed[kind, default: 0] += lines.removed
        }
        return stats
    }

    /// Counts the lines of the files git doesn't track yet.
    private static func newFiles(_ cwd: String, untracked: [String]?, remotes: Remotes) throws -> LineStats {
        var stats = LineStats()
        // The lines of new files that git doesn't track yet are all additions (small text files only). On a remote
        // project's host, they are counted there.
        if let host = remotes.of(cwd) {
            let out = try host.run("cd \(RemoteHost.cdArg(host.path)) && " + untrackedLines, timeLimit: 60)
            for line in String(decoding: out, as: UTF8.self).split(separator: "\n") {
                let fields = line.split(separator: "\t", maxSplits: 1)
                guard fields.count == 2, let count = Int(fields[0].trimmingCharacters(in: .whitespaces)) else {
                    continue
                }
                stats.added[LineStats.kind(String(fields[1])), default: 0] += count
            }
            return stats
        }
        let paths =
            try untracked
            ?? run(["ls-files", "--others", "--exclude-standard", "-z"], cwd: cwd, remotes: remotes).split(
                separator: "\0"
            ).map(String.init)
        for path in paths.prefix(500) {
            guard let lines = lineCount(URL(fileURLWithPath: cwd).appendingPathComponent(path)) else { continue }
            stats.added[LineStats.kind(path), default: 0] += lines
        }
        return stats
    }

    /// Returns the line count of a text file under 1 MB, or nil when the file is bigger, binary or gone. A file is read
    /// again only when its size or date changed, so an agent writing one file doesn't make every other new file be read
    /// again on each change.
    static func lineCount(_ url: URL) -> Int? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
            let size = values.fileSize, size < 1_000_000
        else { return nil }
        let stamp = LineCount(size: size, date: values.contentModificationDate)
        if let known = lineCounts.withLock({ $0[url.path] }), known.stamp == stamp { return known.lines }
        let lines = Data(contentsIfAny: url).flatMap { data in
            data.contains(0) ? nil : data.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 }
        }
        lineCounts.withLock {
            if $0.count >= 5_000 { $0.removeAll() }   // Limit: 5,000 files remembered, then forgotten at once
            $0[url.path] = (stamp, lines)
        }
        return lines
    }

    private struct LineCount: Equatable {
        var size: Int, date: Date?
    }
    private static let lineCounts = OSAllocatedUnfairLock<[String: (stamp: LineCount, lines: Int?)]>(initialState: [:])

    /// A sh script, run in a repository, that prints "lines\tpath" for each of its first 500 new files that is text
    /// under 1 MB. Paths with a line break in them are skipped.
    static let untrackedLines =
        #"git -c core.quotePath=false ls-files --others --exclude-standard | head -n 500 | while IFS= read -r f; do "#
        + #"[ -f "$f" ] && [ "$(wc -c < "$f")" -lt 1000000 ] && grep -Iq . "$f" && printf '%s\t%s\n' "$(wc -l < "$f")" "$f"; "#
        + "done; exit 0"
}

extension Git {
    /// When commits were made in the checkout at `path` since `since`, the latest first: read from its HEAD's own log,
    /// so a pull or a merge that brought others' commits isn't one. Empty in a folder without git.
    public static func commitsMade(_ path: String, since: Date, remotes: Remotes) throws -> [Date] {
        guard succeeds(["rev-parse", "--verify", "-q", "HEAD"], cwd: path, remotes: remotes) else { return [] }
        return try run(["reflog", "show", "--date=unix", "--format=%gd %gs", "HEAD"], cwd: path, remotes: remotes)
            .split(separator: "\n").compactMap { line in
                line.prefixMatch(of: /HEAD@\{(\d+)\} commit(?: \((?:amend|initial)\))?:/)
                    .flatMap { TimeInterval(String($0.1)) }.map(Date.init(timeIntervalSince1970:))
            }
            .filter { $0 >= since }
    }

    /// How many commits of what is checked out were made on each day ("yyyy-MM-dd", local time) since `since`, by the
    /// day a commit came in (git's committer date). Empty before the first commit and in a folder without git.
    public static func commitsByDay(_ path: String, since: Date, remotes: Remotes) throws -> [String: Int] {
        guard succeeds(["rev-parse", "--verify", "-q", "HEAD"], cwd: path, remotes: remotes) else { return [:] }
        let days = try run(
            [
                "log", "--since=\(Int(since.timeIntervalSince1970))", "--date=format-local:%Y-%m-%d", "--format=%cd",
                "HEAD", "--"
            ], cwd: path, remotes: remotes)
        return Dictionary(days.split(separator: "\n").map { (String($0), 1) }, uniquingKeysWith: +)
    }
}
