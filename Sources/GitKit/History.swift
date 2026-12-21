import Core
import Foundation

extension Git {
    /// The first `limit` commits of every branch, tag and remote (with `head`, of what is checked out), newest first,
    /// with graph lanes. With `whole`, no line is cut, however far it runs.
    public static func graph(
        _ path: String, limit: Int, remotes: Remotes, whole: Bool = false, head: Bool = false
    ) throws -> (commits: [GraphCommit], more: Bool) {
        let read = try log(["--topo-order", "-n\(limit + 1)"] + tips(head: head), in: path, remotes: remotes)
        var rows = Array(read.prefix(limit))
        let layouts = lanes(
            rows.map { ($0.hash, $0.parents) }, trunk: trunk(rows.map { ($0.hash, $0.parents, $0.refs) }),
            reach: whole ? .max : graphReach)
        for (index, layout) in layouts.enumerated() {
            rows[index].lane = layout.lane
            rows[index].top = layout.top
            rows[index].bottom = layout.bottom
            rows[index].line = layout.line
            rows[index].topLines = layout.topLines
            rows[index].bottomLines = layout.bottomLines
            rows[index].cutOut = layout.cutOut
            rows[index].cutIn = layout.cutIn
        }
        return (rows, read.count > limit)
    }

    /// The newest `limit` commits whose message, author or hash has `text`, in any case. Git looks for it, so a long
    /// history is never read whole here. They have no lines: what is between them isn't in the list.
    public static func find(
        _ text: String, in path: String, head: Bool, limit: Int, remotes: Remotes
    ) throws -> (commits: [GraphCommit], more: Bool) {
        let words = ["-i", "--fixed-strings", "-n\(limit + 1)"]
        // A message and an author together would ask for commits that have both.
        var found = try ["--grep=\(text)", "--author=\(text)"].flatMap {
            try log(words + [$0] + tips(head: head), in: path, remotes: remotes)
        }
        if (4...64).contains(text.count), text.allSatisfy(\.isHexDigit) {
            // Nothing (1) when no commit has it, 128 when several do.
            let hash = try line(
                ["rev-parse", "--verify", "--quiet", text + "^{commit}"], cwd: path, ok: [0, 1, 128], remotes: remotes)
            if !hash.isEmpty { found += try log(["--no-walk", hash], in: path, remotes: remotes) }
        }
        var seen: Set<String> = []
        found = found.filter { seen.insert($0.hash).inserted }.sorted { $0.date > $1.date }
        return (Array(found.prefix(limit)), found.count > limit)
    }

    private static func tips(head: Bool) -> [String] {
        head ? ["HEAD"] : ["--branches", "--tags", "--remotes", "HEAD"]
    }

    /// The commits `git log` gives for `arguments`, in its order, with no graph lanes yet.
    private static func log(_ arguments: [String], in path: String, remotes: Remotes) throws -> [GraphCommit] {
        let format = "%H%x1f%P%x1f%an%x1f%at%x1f%D%x1f%s%x1f%b%x1e"
        let raw = try run(["log", "--format=\(format)"] + arguments + ["--"], cwd: path, remotes: remotes)
        return raw.split(separator: "\u{1e}").compactMap { record in
            let fields = record.trimmingCharacters(in: .newlines).split(
                separator: "\u{1f}", maxSplits: 6, omittingEmptySubsequences: false
            )
            .map(String.init)
            guard fields.count == 7 else { return nil }
            return GraphCommit(
                hash: fields[0], parents: fields[1].split(separator: " ").map(String.init), author: fields[2],
                date: Double(fields[3]) ?? 0, subject: fields[5],
                refs: fields[4].isEmpty ? [] : fields[4].components(separatedBy: ", "), lane: 0, top: [], bottom: [],
                title: pullRequestTitle(subject: fields[5], body: fields[6]))
        }
    }

    /// The title of the pull request a merge brought in: GitHub writes it as the body's first line, under "Merge pull
    /// request #12 from owner/branch". Limit: other hosts' merges keep their subject.
    static func pullRequestTitle(subject: String, body: String) -> String? {
        guard subject.hasPrefix("Merge pull request #") else { return nil }
        return body.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// Files a commit changed against its first parent: `[(status letter, path)]`.
    /// `-z`: "M\0path\0" or, renamed or copied, "R100\0old\0new\0".
    public static func commitFiles(_ path: String, commit: String, remotes: Remotes) throws -> [FileChange] {
        var entries = try run(
            ["show", "--format=", "--name-status", "-z", "-M", "-m", "--first-parent", rev(commit)], cwd: path,
            remotes: remotes
        )
        .nulFields().map(String.init)[...]
        var out: [FileChange] = []
        while let status = entries.popFirst()?.first {
            let count = status == "R" || status == "C" ? 2 : 1
            guard let name = entries.prefix(count).last else { break }
            entries = entries.dropFirst(count)
            out.append(FileChange(path: name, index: String(status), worktree: "."))
        }
        return out
    }

    /// The body of a commit's message, its author's email and its size against the first parent, in one git run.
    /// A binary file counts as a file, not as lines.
    public static func commitDetails(_ path: String, commit: String, remotes: Remotes) throws -> CommitDetails {
        let out = try run(
            ["show", "--numstat", "--format=%ae%x1f%b%x1e", "-M", "-m", "--first-parent", rev(commit)], cwd: path,
            remotes: remotes)
        let parts = out.split(separator: "\u{1e}", maxSplits: 1, omittingEmptySubsequences: false)
        let head = (parts.first ?? "").split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false)
        var details = CommitDetails(
            body: head.count > 1 ? head[1].trimmingCharacters(in: .whitespacesAndNewlines) : "",
            email: String(head.first ?? ""), files: 0, added: 0, removed: 0)
        for line in (parts.count > 1 ? parts[1] : "").split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 2)
            guard fields.count == 3 else { continue }
            let added = Int(fields[0]) ?? 0, removed = Int(fields[1]) ?? 0
            details.files += 1
            details.added += added
            details.removed += removed
            let file = FileLines(path: renamed(fields[2]), added: added, removed: removed)
            details.lines = (details.lines ?? []) + [file]
        }
        return details
    }

    /// The path after a rename as numstat writes it: "src/{a.txt => b.txt}" or "a.txt => b.txt" is "src/b.txt".
    static func renamed(_ path: Substring) -> String {
        guard let arrow = path.range(of: " => ") else { return String(path) }
        guard let open = path[..<arrow.lowerBound].lastIndex(of: "{"),
            let close = path[arrow.upperBound...].firstIndex(of: "}")
        else { return String(path[arrow.upperBound...]) }
        let joined = path[..<open] + path[arrow.upperBound..<close] + path[path.index(after: close)...]
        // "src/{ => new}/f" leaves "src//f", and "{old => }/f" leaves "/f".
        return joined.replacingOccurrences(of: "//", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Returns the branches and where HEAD is. Source Control reads this on every change in the folder, so one
    /// for-each-ref answers what took five git processes (each an ssh round trip for a remote project). When HEAD is
    /// detached, or before the first commit, git is asked about HEAD itself.
    public static func branches(_ path: String, remotes: Remotes) throws -> BranchInfo {
        let refs = try run(
            [
                "for-each-ref",
                "--format=%(HEAD)%00%(refname)%00%(objectname:short)%00%(upstream:short)%00%(upstream:track,nobracket)",
                "refs/heads", "refs/remotes"
            ], cwd: path, remotes: remotes)
        var info = BranchInfo(
            current: nil, head: nil, local: [], remote: [], upstream: nil, ahead: nil, behind: nil, merging: false)
        for line in refs.split(separator: "\n") {
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 5 else { continue }
            if fields[1].hasPrefix("refs/remotes/") {
                if !fields[1].hasSuffix("/HEAD") {
                    info.remote.append(String(fields[1].dropFirst("refs/remotes/".count)))
                }
                continue
            }
            let name = String(fields[1].dropFirst("refs/heads/".count))
            guard Git.isRevision(name) else { continue }   // an option-like name isn't offered (nor pushed, merged…)
            info.local.append(name)
            guard fields[0] == "*" else { continue }
            info.current = name
            info.head = fields[2]
            guard !fields[3].isEmpty, fields[4] != "gone" else { continue }   // "gone" means the upstream was deleted
            info.upstream = fields[3]
            info.ahead = 0
            info.behind = 0
            for part in fields[4].split(separator: ",") {   // "ahead 2, behind 1"; "" when even
                let words = part.split(separator: " ")
                if words.count == 2, words[0] == "ahead" {
                    info.ahead = Int(words[1])
                } else if words.count == 2, words[0] == "behind" {
                    info.behind = Int(words[1])
                }
            }
        }
        if info.current == nil {
            let symbolic = try line(["symbolic-ref", "--short", "-q", "HEAD"], cwd: path, ok: [0, 1], remotes: remotes)
            info.current = Git.isRevision(symbolic) ? symbolic : nil
            info.head = try? line(["rev-parse", "--short", "HEAD"], cwd: path, remotes: remotes)
        }
        // Without an upstream (never pushed, or its branch deleted), ahead counts the commits on no remote yet, as the
        // graph marks them.
        if info.upstream == nil, info.current != nil, info.head != nil, !info.remote.isEmpty,
            let count = Int(
                (try? line(["rev-list", "--count", "HEAD", "--not", "--remotes"], cwd: path, remotes: remotes)) ?? "")
        {
            info.ahead = count
        }
        // With no remote at all, the whole branch is still to publish. `git remote` runs only without remote branches.
        if info.remote.isEmpty, info.head != nil, try run(["remote"], cwd: path, remotes: remotes).isEmpty,
            let count = Int(try line(["rev-list", "--count", "HEAD"], cwd: path, remotes: remotes))
        {
            info.unpublished = count
        }
        info.merging = isMerging(path, remotes: remotes)
        return info
    }

    /// Returns the newest `limit` commits that a push would send and a pull would bring. With an upstream, HEAD is
    /// compared with it. Without one (never pushed, or its branch deleted), the outgoing commits are those on no remote
    /// branch yet, as `branches` counts them.
    public static func unsynced(_ path: String, limit: Int = 5, remotes: Remotes) throws -> Unsynced {
        var lists = try unsyncedLists(path, limit: limit, remotes: remotes)
        lists.fetched = try lastFetch(path, remotes: remotes)
        return lists
    }

    /// Returns when FETCH_HEAD was written, because git writes it on every fetch and pull, whether anything came or
    /// not. A remote project's FETCH_HEAD isn't read, because that would cost one more ssh round trip for a word in a
    /// popover.
    static func lastFetch(_ path: String, remotes: Remotes) throws -> Double? {
        guard remotes.of(path) == nil else { return nil }
        let file = try fetchHead(path, remotes: remotes)
        return file.isEmpty ? nil : FileManager.default.modified(file)?.timeIntervalSince1970
    }

    private static func unsyncedLists(_ path: String, limit: Int, remotes: Remotes) throws -> Unsynced {
        func commits(_ range: [String]) throws -> [Unsynced.Commit] {
            try run(
                ["log", "--format=%h%x09%an%x09%at%x09%s", "-n\(max(1, limit))"] + range, cwd: path, remotes: remotes
            )
            .split(separator: "\n").compactMap { line in
                let fields = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
                return fields.count == 4
                    ? Unsynced.Commit(
                        hash: String(fields[0]), subject: String(fields[3]), author: String(fields[1]),
                        date: Double(fields[2]) ?? 0) : nil
            }
        }
        // Exit status 128 means no upstream (or its branch was deleted), and then git prints nothing.
        if !(try run(["rev-parse", "--abbrev-ref", "@{upstream}"], cwd: path, ok: [0, 128], remotes: remotes)).isEmpty {
            return Unsynced(outgoing: try commits(["@{upstream}..HEAD"]), incoming: try commits(["HEAD..@{upstream}"]))
        }
        // Nothing to compare with before the first commit, or while no remote branch exists (a push has nowhere to land yet).
        let remote = try run(["for-each-ref", "--format=%(refname)", "refs/remotes"], cwd: path, remotes: remotes)
        let head = try run(["rev-parse", "--verify", "-q", "HEAD"], cwd: path, ok: [0, 1], remotes: remotes)
        guard remote.split(separator: "\n").contains(where: { !$0.hasSuffix("/HEAD") }), !head.isEmpty else {
            return Unsynced(outgoing: [], incoming: [])
        }
        return Unsynced(outgoing: try commits(["HEAD", "--not", "--remotes"]), incoming: [])
    }

    /// Switch to a local branch, a remote one (creates the tracking branch), or a new one.
    public static func switchBranch(
        _ path: String, to name: String, create: Bool = false, remote: Bool = false, remotes: Remotes
    ) throws {
        let local = remote ? String(name.drop { $0 != "/" }.dropFirst()) : name
        // Checked as git will read it, after "origin/" is taken off: "origin/-Cmain" would be `git switch -Cmain`.
        guard !local.hasPrefix("-"), !name.hasPrefix("-") else {
            throw GitError.refused("“\(name)” isn't a branch name.")
        }
        if create {
            try run(["switch", "-c", name], cwd: path, remotes: remotes)
            return
        }
        try run(["switch", local], cwd: path, remotes: remotes)
    }

    /// Undoes working-tree changes: tracked files go back to the index, and untracked files are deleted. Returns the
    /// patch that puts them back (`putBack`). A change too big to keep that way is refused, and nothing is discarded.
    @discardableResult
    /// `keep` gets the patch before anything changes, and nothing changes if it throws, so what's thrown away is kept
    /// first.
    public static func discard(
        _ path: String, files: [String], remotes: Remotes, keep: (Data) throws -> Void = { _ in }
    ) throws -> Data {
        let untracked = Set(try status(path, remotes: remotes).filter(\.untracked).map(\.path))
        let (newFiles, tracked) = (files.filter { untracked.contains($0) }, files.filter { !untracked.contains($0) })
        // Fixed prefixes and no colour, because a user's diff.noprefix or color.diff=always would give a patch that
        // `git apply` can't take.
        let plain = ["--binary", "--no-color", "--src-prefix=a/", "--dst-prefix=b/"]
        let changes = { try runData(["diff"] + plain + ["--"] + literal(tracked), cwd: path, remotes: remotes) }
        var back = Data(), ofTracked = Data()
        do {
            if !tracked.isEmpty { ofTracked = try changes() }
            back = ofTracked
            for file in newFiles {
                back += try runData(
                    ["diff"] + plain + ["--no-index", "--", "/dev/null", file], cwd: path, ok: [0, 1], remotes: remotes)
            }
            // The patch of all the files is held in the daemon for a minute, so its size is limited.
            if back.count > Subprocess.outputLimit { throw GitError.tooMuch }
        } catch GitError.tooMuch {   // any other failure says what it was
            throw GitError.refused(
                "This change is too big to keep for Undo, so Kelp left it as it is: "
                    + "discard it in a terminal (git restore) if you're sure.")
        }
        try keep(back)
        if !tracked.isEmpty {
            // An edit saved since the patch was taken isn't in the patch, and would be lost with no undo. So the
            // files are read again right before they are written, and nothing is discarded if they changed.
            // Limit: one saved between this diff and the restore, the next git run (milliseconds; a round trip on a
            // host), still goes.
            guard try changes() == ofTracked else {
                throw GitError.refused(
                    "The files changed while they were being discarded, so they were left as they are.")
            }
            try run(["restore", "--worktree", "--"] + literal(tracked), cwd: path, remotes: remotes)
        }
        // New files go to the Trash on this Mac: should Undo fail, they are still there to put back.
        if remotes.of(path) == nil {
            for file in newFiles { try Trash.move(URL(fileURLWithPath: path).appendingPathComponent(file)) }
        } else if !newFiles.isEmpty {
            // A host has no Trash, so `back` holds each new file whole (a binary patch). Once this has run, that is
            // the only copy, for as long as the caller keeps it.
            // Limit: a new file saved again between its diff above and here goes as it is now.
            try run(["clean", "-f", "-q", "--"] + literal(newFiles), cwd: path, remotes: remotes)
        }
        return back
    }

    /// Applies again what a discard threw away: the patch from `discard`, or with `hunk`, a single hunk's patch
    /// (`FileDiff.patch(hunk:)`). git changes nothing in a file that has moved on since, so a newer edit is never
    /// written over. A discard that failed partway left some files as they were. Those are left alone, and the rest are
    /// put back, each file on its own.
    public static func putBack(_ path: String, patch: Data, hunk: Bool, remotes: Remotes) throws {
        let apply = ["apply"] + (hunk ? ["--recount", "--unidiff-zero"] : ["--binary"]) + ["-"]
        do { try runData(apply, cwd: path, stdin: patch, remotes: remotes) } catch {
            let files = perFile(patch)
            guard !hunk, files.count > 1 else { throw error }
            var back = 0, gone = 0, refused: Error?
            for part in files {
                // A file already as the patch leaves it (its undo applies) is left alone, and isn't counted as one to
                // put back.
                do {
                    try runData(["apply", "--binary", "-R", "--check", "-"], cwd: path, stdin: part, remotes: remotes)
                } catch {
                    gone += 1
                    do {
                        try runData(apply, cwd: path, stdin: part, remotes: remotes)
                        back += 1
                    } catch { refused = refused ?? error }
                }
            }
            if let refused {
                guard back > 0 else { throw refused }
                throw PartlyPutBack(back: back, of: gone, why: (refused as? GitError)?.message ?? "\(refused)")
            }
        }
    }

    /// Thrown when some of a discard's files were put back and the rest were refused, because they changed since. A
    /// later try puts those back once they're as they were.
    public struct PartlyPutBack: Error { public let back: Int, of: Int, why: String }

    /// A patch cut at each file's `diff --git` line.
    static func perFile(_ patch: Data) -> [Data] {
        let mark = Data("\ndiff --git ".utf8)
        var parts: [Data] = [], start = patch.startIndex, from = patch.startIndex
        while let found = patch.range(of: mark, in: from..<patch.endIndex) {
            parts.append(patch[start...found.lowerBound])
            start = found.lowerBound + 1
            from = found.upperBound
        }
        parts.append(patch[start...])
        return parts.filter { !$0.isEmpty }
    }

    public typealias Remote = GitRemoteOp.Step

    public static func remote(_ path: String, _ op: Remote, remotes: Remotes) throws {
        switch op {
        case .pull:
            // Diverged branches make git refuse until it's told how to reconcile them. When neither pull.rebase nor
            // pull.ff is set (the user's own answer), Kelp merges, which is the first of git's hints.
            let chosen = try ["pull.rebase", "pull.ff"].contains {
                !(try run(["config", "--get", $0], cwd: path, ok: [0, 1], remotes: remotes)).isEmpty
            }
            try run(["pull"] + (chosen ? [] : ["--no-rebase"]), cwd: path, remotes: remotes)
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

    /// Pop puts staged changes back as staged when it can (`--index`), like VS Code.
    public static func stash(_ path: String, pop: Bool, remotes: Remotes) throws {
        guard pop else {
            try run(["stash", "push", "--include-untracked"], cwd: path, remotes: remotes)
            return
        }
        if (try? run(["stash", "pop", "--index"], cwd: path, remotes: remotes)) == nil {
            try run(["stash", "pop"], cwd: path, remotes: remotes)
        }
    }
}
