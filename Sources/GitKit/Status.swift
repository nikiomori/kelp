import Core
import Foundation

extension Git {
    /// Parse `git status --porcelain=v2 -z`: entries end in NUL, paths are as they are (no quoting), and a rename's
    /// entry is followed by its old path. Renames report the new path. The first `limit` entries.
    public static func parseStatus(_ output: String, limit: Int = .max) -> [FileChange] {
        var out: [FileChange] = [], oldPath = false
        // Byte by byte: a status lists every untracked file, and fields split by Character were 7× slower.
        for entry in output.utf8.split(separator: 0) {
            if oldPath {
                oldPath = false
                continue
            }
            if out.count >= limit { break }
            guard let kind = entry.first.map({ Character(UnicodeScalar($0)) }) else { continue }
            oldPath = kind == "2"
            func text(_ bytes: Substring.UTF8View) -> String { String(Substring(bytes)) }
            switch kind {
            case "?":
                out.append(FileChange(path: text(entry.dropFirst(2)), index: "?", worktree: "?"))
            case "1", "2", "u":   // the path is the last field
                let count = kind == "1" ? 9 : (kind == "2" ? 10 : 11)
                let fields = entry.split(separator: 32, maxSplits: count - 1, omittingEmptySubsequences: false)
                guard fields.count >= count else { continue }
                let xy = fields[1].map { String(Character(UnicodeScalar($0))) }
                guard kind != "u" else {
                    out.append(FileChange(path: text(fields[10]), index: "U", worktree: "U"))
                    continue
                }
                guard xy.count == 2 else { continue }
                out.append(FileChange(path: text(fields[count - 1]), index: xy[0], worktree: xy[1]))
            default: break
            }
        }
        return out
    }

    /// Returns the repository's status. With `only`, it returns one file's status, because a diff of one file mustn't
    /// walk every untracked folder in the repository. With `limit`, it returns the first that many entries
    /// (`FileChange.limit` for what's shown), and git's output past them is read and dropped. Without a limit, it
    /// returns all of them or an error.
    public static func status(_ path: String, only file: String? = nil, limit: Int = .max, remotes: Remotes)
        throws -> [FileChange]
    {
        let args = ["status", "--porcelain=v2", "-z", "-uall"] + (file.map { ["--"] + literal([$0]) } ?? [])
        let output = try runPart(args, cwd: path, limit: Subprocess.outputLimit, remotes: remotes)
        let changes = parseStatus(
            wholeEntries(output, 0), limit: limit
        )
        guard !output.truncated || changes.count >= limit else { throw GitError.tooMuch }
        return changes
    }
}
