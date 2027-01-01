import Core
import Foundation
import os

extension Git {
    /// Counts the lines added and removed in the working tree.
    public static func lineStats(_ cwd: String, remotes: Remotes) throws -> LineStats {
        try sum(sinceHead(cwd, remotes)).adding(newFiles(cwd, remotes: remotes))
    }

    /// Counts the lines of `changes`, a status just read: all of them, as `lineStats` does, and with `sections` each
    /// section's, as `sectionStats` does, when some are staged and others aren't (else nil). Git runs only for what the
    /// status leaves open, because this is asked each time an agent writes a file.
    public static func lineStats(
        _ cwd: String, of changes: [FileChange], sections: Bool, remotes: Remotes
    ) throws -> (all: LineStats, staged: LineStats?, unstaged: LineStats?) {
        let tracked = changes.filter { !$0.untracked }, groups = ChangeGroups(changes)
        // The new files are those the status listed, unless it listed only the first `FileChange.limit`.
        let untracked = changes.count < FileChange.limit ? changes.filter(\.untracked).map(\.path) : nil
        let files = tracked.isEmpty && untracked != nil ? [] : try sinceHead(cwd, remotes)
        let new = untracked == [] ? LineStats() : try newFiles(cwd, untracked: untracked, remotes: remotes)
        let all = sum(files).adding(new)
        guard sections, !groups.staged.isEmpty, !(groups.changes + groups.merge).isEmpty else { return (all, nil, nil) }
        // A file changed in one section only has the same lines there as against HEAD, so the diff just read tells both
        // sections. Not so with a file staged and edited again or a conflicted one, nor when the diff lists other files
        // than the status, which leaves out a renamed file's old path. Then each section takes a diff of its own.
        guard tracked.allSatisfy({ $0.staged != $0.unstaged }), files.map(\.path) == tracked.map(\.path) else {
            let each = gitLog.attempt("counting each section's lines in \(cwd)") {
                try sectionStats(cwd, new: new, remotes: remotes)
            }
            return (all, each?.staged, each?.unstaged)
        }
        let placed = zip(tracked, files)
        return (
            all, sum(placed.filter { $0.0.staged }.map(\.1)), sum(placed.filter { $0.0.unstaged }.map(\.1)).adding(new)
        )
    }

    /// Counts the lines of the staged changes, and of the changes not staged yet with the new files (`new`, when they
    /// are counted already), each as its section in Source Control lists them. A conflicted file is in neither.
    public static func sectionStats(
        _ cwd: String, new: LineStats? = nil, remotes: Remotes
    ) throws -> (staged: LineStats, unstaged: LineStats) {
        let staged = try numstat("--cached", cwd, remotes), unstaged = try numstat(nil, cwd, remotes)
        return (sum(staged), sum(unstaged).adding(try new ?? newFiles(cwd, remotes: remotes)))
    }

    /// A file a diff lists, and its lines added and removed (nil for a binary file).
    private typealias Counted = (path: String, lines: (added: Int, removed: Int)?)

    /// Before the first commit there's no HEAD, so the staged files are all there is.
    private static func sinceHead(_ cwd: String, _ remotes: Remotes) throws -> [Counted] {
        try (try? numstat("HEAD", cwd, remotes)) ?? numstat("--cached", cwd, remotes)
    }

    /// What `git diff` lists against `base` (HEAD, or the index with nil), or in the index with "--cached".
    private static func numstat(_ base: String?, _ cwd: String, _ remotes: Remotes) throws -> [Counted] {
        let out = try run(
            ["diff"] + (base.map { [$0] } ?? []) + ["--numstat", "--no-renames", "-z"], cwd: cwd, remotes: remotes)
        return out.nulFields().compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 2)
            guard fields.count == 3 else { return nil }
            // A count of "-" means a binary file.
            guard let added = Int(fields[0]), let removed = Int(fields[1]) else { return (String(fields[2]), nil) }
            return (String(fields[2]), (added, removed))
        }
    }

    private static func sum(_ files: [Counted]) -> LineStats {
        var counted: [String: (added: Int, removed: Int)?] = [:]
        for case (let path, let lines?) in files {
            // Against the index a conflicted file comes twice, as unmerged and against this branch's side.
            counted[path] = counted.keys.contains(path) ? .some(nil) : lines
        }
        var stats = LineStats()
        for case (let path, let lines?) in counted {
            let kind = LineStats.kind(path)
            stats.added[kind, default: 0] += lines.added
            stats.removed[kind, default: 0] += lines.removed
        }
        return stats
    }

    /// Counts the lines of the files git doesn't track yet. `untracked` holds those that a status just listed (`git
    /// status -uall`'s "?" entries), so they aren't listed again.
    private static func newFiles(_ cwd: String, untracked: [String]? = nil, remotes: Remotes) throws -> LineStats {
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
