import Core
import Foundation
import os

/// Project files and search. Uses git so .gitignore is honoured exactly like in a terminal.
extension ProjectFiles {
    /// Returns the first `limit` tracked files and untracked files that aren't ignored, as relative paths. A tracked
    /// file deleted from the folder is left out, because git tags it "R" (one git process instead of a stat per file,
    /// and it works on a remote host too). Outside a sparse checkout's cone ("S", never checked by git), a file is kept
    /// only if it exists.
    public static func list(_ root: String, limit: Int = listLimit, remotes: Remotes) throws -> [String] {
        let args = ["ls-files", "-t", "--cached", "--others", "--deleted", "--exclude-standard", "-z"]
        let output: (data: Data, truncated: Bool)
        do {
            output = try Git.runPart(args, cwd: root, limit: Subprocess.outputLimit, remotes: remotes)
        } catch  where outsideGit(error) {
            let names = Git.nestedRepos(root)
            guard !names.isEmpty else { return walk(root, limit: limit) }
            // A folder that holds repositories side by side (`RepoKey`): each one's files as git lists them, under its
            // name, then the rest of the folder as it is.
            var files: [String] = []
            for name in names where files.count < limit {
                files += try list(root + "/" + name, limit: limit - files.count, remotes: remotes).map {
                    name + "/" + $0
                }
            }
            return files + walk(root, limit: limit - files.count, skipping: Set(names))
        }
        let lines: [Substring] = Git.wholeEntries(output, 0)
            .split(separator: "\0").filter { $0.count > 2 }
        let gone = Set(lines.filter { $0.hasPrefix("R ") }.map { $0.dropFirst(2) })
        let remote = remotes.of(root) != nil
        let files =
            lines.lazy.filter { entry in
                guard !entry.hasPrefix("R "), !gone.contains(entry.dropFirst(2)) else { return false }
                return !entry.hasPrefix("S ") || remote
                    || FileManager.default.fileExists(atPath: root + "/" + entry.dropFirst(2))
            }.prefix(limit).map { String($0.dropFirst(2)) } as [String]
        guard !output.truncated || files.count >= limit else { throw GitError.tooMuch }
        return files
    }

    /// Returns the listed files (`list`) of `smallest` bytes or more, as relative path → bytes (`files.big`). Here each
    /// listed file is looked at once (a stat, no reading). On a host, `find` picks them out of git's list there, and
    /// `wc -c` sizes the few it finds.
    /// Limit: on a host, a folder outside git lists nothing, and a path starting with "-" is skipped by `find`.
    public static func big(_ root: String, smallest: Int, remotes: Remotes) throws -> [String: Int] {
        if let host = remotes.of(root) {
            return sizes(String(decoding: try host.run(bigScript(host.path, smallest: smallest), timeLimit: 60), as: UTF8.self))
        }
        var out: [String: Int] = [:]
        for path in try list(root, remotes: remotes) {
            var info = stat()
            guard lstat(root + "/" + path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= smallest
            else { continue }
            out[path] = Int(info.st_size)
        }
        return out
    }

    /// The script for sh on a host behind `big`: "bytes<TAB>path" for each file git lists of `smallest` bytes or more.
    static func bigScript(_ path: String, smallest: Int) -> String {
        let size = #"for f; do printf '%s\t%s\n' "$(wc -c < "$f" | tr -d ' ')" "$f"; done"#
        let pick =
            #"[ $# -gt 0 ] && find "$@" -prune -type f -size +\#(smallest - 1)c -exec sh -c "# + ShellQuote.word(size)
            + " sh {} +"
        return "cd \(RemoteHost.cdArg(path)) && git ls-files -z --cached --others --exclude-standard "
            + "| xargs -0 sh -c \(ShellQuote.word(pick)) sh; true"
    }

    /// Reads "bytes<TAB>path" lines.
    static func sizes(_ lines: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for line in lines.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 1)
            guard fields.count == 2, let bytes = Int(fields[0]) else { continue }
            out[String(fields[1])] = bytes
        }
        return out
    }

    /// Returns the first `limit` paths that git ignores (`files.ignored`). A folder ignored whole is one entry ending
    /// with "/", and isn't opened (.build/, node_modules/). With `folder` set to one of those, this returns what's in
    /// it, one level deep, read from the folder.
    /// Limit: on a host a name with a newline in it reads as two.
    public static func ignored(_ root: String, folder: String? = nil, limit: Int = listLimit, remotes: Remotes)
        throws -> [String]
    {
        guard let folder else {
            let args = ["ls-files", "--others", "--ignored", "--exclude-standard", "--directory", "-z"]
            let output: (data: Data, truncated: Bool)
            do { output = try Git.runPart(args, cwd: root, limit: Subprocess.outputLimit, remotes: remotes) } catch
                where outsideGit(error)
            {
                // In a folder that holds repositories side by side, each one's, under its name.
                return try Git.nestedRepos(root).flatMap { name in
                    try ignored(root + "/" + name, limit: limit, remotes: remotes).map { name + "/" + $0 }
                }.prefix(limit).map { $0 }
            }
            return Array(
                Git.wholeEntries(output, 0)
                    .split(separator: "\0").prefix(limit).map(String.init))
        }
        let dir = folder.hasSuffix("/") ? folder : folder + "/"
        guard !dir.hasPrefix("/"), !dir.split(separator: "/").contains("..") else {
            throw GitError.refused("“\(dir)” isn't in the workspace.")
        }
        let names: [String]
        if let host = remotes.of(root) {
            names = String(
                decoding: try host.run("cd \(RemoteHost.cdArg(host.path + "/" + dir)) && ls -1Ap"), as: UTF8.self
            )
            .split(separator: "\n").map(String.init)
        } else {
            names = try FileManager.default.contentsOfDirectory(atPath: root + "/" + dir).map { name in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: root + "/" + dir + name, isDirectory: &isDir)
                    && isDir.boolValue ? name + "/" : name
            }
        }
        return names.prefix(limit).map { dir + $0 }
    }

    /// Whether the error says there is no repository around the folder, as for a project added without git.
    static func outsideGit(_ error: Error) -> Bool {
        (error as? GitError)?.stderr?.contains("not a git repository") == true
    }

    /// Lists a folder without git by walking it here. Limit: hidden files and folders are left out, as there's no
    /// .gitignore to say what else to skip (.venv, .cache); a folder with more than `limit` files (node_modules) shows
    /// the first ones.
    /// The top folders in `skipping` are left out (the repositories a folder holds, which git lists).
    static func walk(_ root: String, limit: Int, skipping: Set<String> = []) -> [String] {
        guard limit > 0, let enumerator = FileManager.default.enumerator(atPath: root) else { return [] }
        var files: [String] = []
        while files.count < limit, let path = enumerator.nextObject() as? String {
            if (path as NSString).lastPathComponent.hasPrefix(".") || skipping.contains(path) {
                enumerator.skipDescendants()
                continue
            }
            if enumerator.fileAttributes?[.type] as? FileAttributeType == .typeRegular { files.append(path) }
        }
        return files
    }

    /// The program that the search box runs in each folder, with its start time, because a pid can later belong to
    /// another program.
    private static let searching = OSAllocatedUnfairLock<[String: (pid: pid_t, start: UInt64?)]>(initialState: [:])

    /// Calls `run` with a `started` callback. The callback stops the program that the last search in `folder` started,
    /// if it still runs, and takes its place. When `folder` is nil, `started` is nil too, for a search that nothing
    /// stops (an agent's).
    static func replacingSearch<T>(in folder: String?, _ run: (((pid_t) -> Void)?) throws -> T) rethrows -> T {
        guard let folder else { return try run(nil) }
        let mine = OSAllocatedUnfairLock<pid_t?>(initialState: nil)
        defer {
            let pid = mine.withLock { $0 }
            searching.withLock { if $0[folder]?.pid == pid { $0[folder] = nil } }
        }
        return try run { pid in
            mine.withLock { $0 = pid }
            let last = searching.withLock { $0.updateValue((pid, Subprocess.started(pid)), forKey: folder) }
            if let last, Subprocess.isRunning(last.pid), Subprocess.started(last.pid) == last.start {
                Subprocess.stopTree(last.pid)
            }
        }
    }

    /// Bundled or system ripgrep, else `git grep`.
    static var ripgrep: String? {
        let bundled = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("rg").path
        return [bundled, "/opt/homebrew/bin/rg", "/usr/local/bin/rg"].compactMap { $0 }.first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    /// Returns the first `limit` matches. What rg or git grep print past `searchOutput` bytes is read and dropped.
    /// `replacing` is for the search box, which runs a search at each pause in the typing and stops the search before
    /// it in the same folder (its rg).
    public static func search(
        _ root: String, query: String, regex: Bool = false, caseSensitive: Bool = false, wholeWord: Bool = false,
        limit: Int = searchLimit, replacing: Bool = false, remotes: Remotes
    ) throws -> [SearchMatch] {
        guard !query.isEmpty else { return [] }
        var args: [String], output: (data: Data, truncated: Bool)
        var rgArgs = [
            "--line-number", "--no-heading", "--null", "--color=never", "--max-columns=300", "--max-count=200"
        ]
        if !regex { rgArgs.append("--fixed-strings") }
        // The same as git grep -i below, because smart-case would honour capitals.
        if !caseSensitive { rgArgs.append("--ignore-case") }
        if wholeWord { rgArgs.append("--word-regexp") }
        var gitArgs = ["grep", "-n", "-z", "--untracked", "-I"]
        gitArgs.append(regex ? "-E" : "-F")   // the same patterns as rg's, near enough: ( is a group, not a character
        if !caseSensitive { gitArgs.append("-i") }
        if wholeWord { gitArgs.append("-w") }
        if let host = remotes.of(root) {
            output = try searchOnHost(host, rg: rgArgs + ["--", query, "."], git: gitArgs + ["-e", query])
        } else if let rg = ripgrep {
            // exit status 1 means no matches
            let found = try replacingSearch(in: replacing ? root : nil) { started in
                try Subprocess.checked(
                    [rg] + rgArgs + ["--", query, "."], cwd: root, ok: [0, 1], limit: searchOutput, started: started)
            }
            output = (found.stdout, found.truncated)
        } else {
            args = gitArgs
            do {
                output = try Git.runPart(
                    args + ["-e", query], cwd: root, ok: [0, 1], limit: searchOutput, remotes: remotes)
            } catch  where outsideGit(error) {
                // For a folder without git, search its files as they are.
                args = args.map { $0 == "--untracked" ? "--no-index" : $0 }
                output = try Git.runPart(
                    args + ["-e", query], cwd: root, ok: [0, 1], limit: searchOutput, remotes: remotes)
            }
        }
        let found = parseGrep(
            Git.wholeEntries(output, 0x0A),
            limit: limit)
        // Output cut off before `limit` matches means lines that long (git grep has no column limit), which are past
        // showing anyway.
        guard !output.truncated || found.count >= limit else {
            throw GitError.refused("Too much matched to show: search for something longer.")
        }
        return found
    }

    /// Searches on a remote project's host, with its rg when it has one, as on this Mac, or else with git grep. Exit
    /// status 1 means no matches either way.
    private static func searchOnHost(_ host: RemoteHost, rg: [String], git: [String]) throws -> (Data, Bool) {
        let quoted = { (args: [String]) in args.map(ShellQuote.word).joined(separator: " ") }
        let script =
            "cd \(RemoteHost.cdArg(host.path)) && if command -v rg >/dev/null 2>&1; then rg \(quoted(rg)); "
            + "else git -c core.quotePath=false \(quoted(git)); fi; s=$?; [ $s -le 1 ] || exit $s"
        let argv = [host.ssh] + host.sshArgs(tty: false) + ["sh -c " + ShellQuote.word(script)]
        let out = try Subprocess.run(
            argv, cwd: NSHomeDirectory(), env: ProcessInfo.processInfo.environment, timeLimit: 120, limit: searchOutput)
        guard out.status == 0, !out.timedOut else {
            throw GitError.failed(args: git, status: out.status, stderr: String(decoding: out.stderr, as: UTF8.self))
        }
        return (out.stdout, out.truncated)
    }

    /// The most bytes a search prints that are kept. 2000 matches of rg's 300 columns and a long path fit several times
    /// over.
    static let searchOutput = 16 << 20

    /// `path NUL line : text` (rg --null) or `path NUL line NUL text` (git grep -z) lines: the path ends at the NUL, so a
    /// file named "a:b.txt" is found like any other.
    public static func parseGrep(_ output: String, limit: Int = .max) -> [SearchMatch] {
        var matches: [SearchMatch] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let nul = line.firstIndex(of: "\0") else { continue }
            var path = String(line[..<nul])
            if path.hasPrefix("./") { path.removeFirst(2) }
            let rest = line[line.index(after: nul)...]
            guard let end = rest.firstIndex(where: { $0 == ":" || $0 == "\0" }), let number = Int(rest[..<end]) else {
                continue
            }
            matches.append(
                SearchMatch(
                    path: path, line: number,
                    text: String(rest[rest.index(after: end)...]).trimmingCharacters(in: .whitespaces)))
            if matches.count >= limit { break }
        }
        return matches
    }
}

extension Git {
    /// Returns which of `paths` (relative to `root`, with a folder ending in "/") .gitignore and the other exclude
    /// files leave out.
    public static func ignored(_ paths: [String], cwd root: String, remotes: Remotes) throws -> Set<String> {
        // The limit is 10 s, because this runs for a watch as files change. When a run takes longer (a held lock, a
        // huge repo), every change counts.
        let out = try runData(
            ["check-ignore", "-z", "--stdin"], cwd: root, stdin: Data(paths.joined(separator: "\0").utf8), ok: [0, 1],
            timeLimit: 10, remotes: remotes)
        return Set(String(decoding: out, as: UTF8.self).split(separator: "\0").map(String.init))
    }
}
