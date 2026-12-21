import Core
import Foundation
import GitKit

/// What the git handlers are given (GitHandlers.swift and CommentHandlers.swift: source control, files and review
/// comments). It holds the workspaces' records, how to reach a remote project's host, what discards threw away, and the
/// sessions that a turn's diff reads and that a review is sent to. It holds less than all of `Sessions`, because a git
/// handler itself starts, wakes and ends no session.
struct SourceControl: Sendable {
    let root: URL
    let store: Store
    let remotes: Remotes
    let live: SessionTable   // a turn's diff is read where its agent works now
    let setup: SessionSetup   // names the agent for a commit's trailer and a comment's author
    /// Types into an agent as `session.send` does, on the agent's lane and waking it. That is the one thing comments
    /// do to a session.
    let send: @Sendable (SessionSend) throws -> Void

    /// The folder of the workspace a client named, or of a chat's own branch (`Store.gitPlace`).
    func folder(_ worktreeId: String) throws -> String { try store.gitPlace(named: worktreeId).path }

    /// The repositories a folder holds side by side when it isn't one itself (`RepoKey`), by name; nil for any other
    /// folder. Then a git method on the folder acts on each repository, and a path's first part names its repository.
    func repos(in folder: String) -> [String]? {
        let names = Git.nestedRepos(folder)   // a remote project's folder here holds only its marker: none
        return names.isEmpty ? nil : names
    }

    /// Where git takes `files`, given relative to `folder`: the folder itself with them all, or, in a folder of
    /// repositories, each repository named by the files' first parts with the rest of their paths, in the files'
    /// order. No files means all of them: then every repository. A path in none of them is refused.
    func places(_ folder: String, _ files: [String]) throws -> [(folder: String, files: [String])] {
        guard let names = repos(in: folder) else { return [(folder, files)] }
        guard !files.isEmpty else { return names.map { (folder + "/" + $0, []) } }
        var out: [(folder: String, files: [String])] = []
        for file in files {
            let (dir, rest) = try place(folder, file, names)
            if let index = out.firstIndex(where: { $0.folder == dir }) {
                out[index].files.append(rest)
            } else {
                out.append((dir, [rest]))
            }
        }
        return out
    }

    /// The repository `file` (relative to `folder`) is in, and its path there, as `places` finds them.
    func place(_ folder: String, _ file: String, _ names: [String]? = nil) throws -> (folder: String, file: String) {
        guard let names = names ?? repos(in: folder) else { return (folder, file) }
        let parts = file.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, names.contains(parts[0]) else {
            throw RPCError.invalidParams("“\(file)” is in none of the folder's repositories.")
        }
        return (folder + "/" + parts[0], parts[1])
    }

    /// Runs `body` in each repository of a folder that holds several, or once in the folder itself. Each result's
    /// paths are under its repository's name (`under`), as the folder names them.
    func each<T>(_ folder: String, _ body: (String) throws -> T) throws -> [(name: String?, value: T)] {
        guard let names = repos(in: folder) else { return [(nil, try body(folder))] }
        return try names.map { ($0, try body(folder + "/" + $0)) }
    }

    /// Returns what an agent's turn changed, and the folder it worked in then (maybe its own worktree). With `turn`, a
    /// turn from the agent's history, the diff runs from that turn's start to where it stopped, or else (it stopped
    /// while Kelp wasn't running) to the next turn's start; up to now for one that still runs. Without `turn`, the same
    /// for the agent's last turn. What changes in the folder after a turn stopped isn't the turn's. A paused agent
    /// isn't woken, because its turns are kept in the store.
    func turnDiff(session: String?, turn: String?) throws -> (folder: String, source: DiffSource) {
        guard let sessionId = session else {
            throw RPCError.invalidParams("Say whose turn to show: an agent's session.")
        }
        guard let rec = try store.session(sessionId) else { throw RPCError.noSession(sessionId) }
        let ls = live[sessionId]
        if let turn {
            let marks = try store.turns(session: sessionId)
            guard let index = marks.firstIndex(where: { $0.id == turn }) else {
                throw RPCError.invalidParams("No such turn of that agent.")
            }
            let mark = marks[index]
            return (mark.folder, Self.turn(mark.tree, to: mark.endTree ?? (index > 0 ? marks[index - 1].tree : nil)))
        }
        // Uses the turn's base in memory, or else the last one kept (the memory is gone after the daemon restarted),
        // in the folder where it was taken.
        if let base = ls?.turnBase {
            return (ls?.turnDir ?? ls?.snapshot.cwd ?? rec.cwd, Self.turn(base, to: ls?.turnEnd))
        }
        guard let last = try store.turns(session: sessionId).first else {
            throw RPCError.invalidParams("That agent hasn't started a turn yet.")
        }
        return (last.folder, Self.turn(last.tree, to: last.endTree))
    }

    /// A turn's diff: from its start to `end`, or up to now without one.
    private static func turn(_ start: String, to end: String?) -> DiffSource {
        end.map { .between(start, $0) } ?? .since(tree: start)
    }

    /// Merges the branch checked out in `workspace` now (a switch makes the record stale) into its project's base
    /// branch, and only the base, in the main checkout. It is refused while either checkout has uncommitted changes, or
    /// while the main one is in the middle of a merge.
    func merge(_ workspace: Worktree, keepConflicts: Bool) throws -> GitMerge.Result {
        guard let repo = try store.repo(workspace.repoId) else { throw RPCError.noProject(workspace.repoId) }
        if try Git.isDirty(workspace.path, remotes: remotes) {
            throw RPCError.invalidParams(
                "The workspace has uncommitted changes: commit or discard them, then merge.")
        }
        // The main checkout is checked too, because a merge (and the abort a conflict brings) must never touch the
        // user's own work there.
        if Git.isMerging(repo.path, remotes: remotes) {
            throw RPCError.invalidParams("The main checkout is in the middle of a merge. Finish or abort it first.")
        }
        if try Git.isDirty(repo.path, remotes: remotes) {
            throw RPCError.invalidParams("The main checkout has uncommitted changes. Commit or stash them first.")
        }
        let branch = (try? Git.currentBranch(workspace.path, remotes: remotes)) ?? workspace.branch
        // On a detached HEAD, "HEAD" would merge the main checkout into itself ("Already up to date") and report
        // success.
        guard branch != "HEAD" else {
            throw RPCError.invalidParams(
                "This workspace isn't on a branch (detached HEAD). Create a branch for its commits, then merge.")
        }
        let res = try Git.merge(
            branch: branch, into: repo.path, onto: repo.baseBranch, keepConflicts: keepConflicts, remotes: remotes)
        return GitMerge.Result(merged: res.merged, conflicts: res.conflicts)
    }

    /// The folder that keeps what discards threw away and the git steps Undo takes back, for a minute
    /// (`git.undoDiscard`, `git.undoStep`). Each is a file named by its folder and the name the caller gave it, so the
    /// Undo still works after the daemon was upgraded in place, restarted or crashed.
    var discards: URL { Self.discards(root) }
    static func discards(_ root: URL) -> URL { root.appendingPathComponent("discarded") }
    private func keptFile(folder: String, name: String?) -> URL {
        discards.appendingPathComponent(Workspaces.digest(folder + "\0" + (name ?? "")) + ".json")
    }
    /// Keeps `discard` under `name` for `folder`, and drops the discards past their minute. It runs before the files
    /// change (`Git.discard`'s `keep`), so a discard whose Undo can't be kept (on a full disk, say) isn't made.
    func keepDiscard(_ discard: Discarded, folder: String, name: String?) throws {
        do { try keep(discard, folder: folder, name: name) } catch {
            throw RPCError.internalError(
                "Nothing was discarded: its Undo couldn't be kept (\(error.localizedDescription)).")
        }
    }
    func keep(_ kept: some Kept, folder: String, name: String?) throws {
        Self.sweepDiscards(root)
        try FileManager.default.createDirectory(at: discards, withIntermediateDirectories: true)
        try JSONEncoder().encode(kept).write(to: keptFile(folder: folder, name: name), options: .atomic)
        // The file is swept after its minute even when nothing else is kept, because a patch can be large.
        let root = root
        DispatchQueue.global().asyncAfter(deadline: .now() + 61) { Self.sweepDiscards(root) }
    }
    func undoDiscard(folder: String, name: String?, _ putBack: (Discarded) throws -> Void) throws -> Bool {
        try take(folder: folder, name: name, putBack)
    }
    /// Hands what is kept under `name` to `use`, if its minute isn't over. The file is moved aside first, so an Undo
    /// happens once and two Undos can't both have it. If `use` throws, it is kept again for another try within its
    /// minute. Returns false when nothing of that kind is kept.
    func take<T: Kept>(folder: String, name: String?, _ use: (T) throws -> Void) throws -> Bool {
        let file = keptFile(folder: folder, name: name), taken = file.appendingPathExtension(UUID().uuidString)
        guard rename(file.path, taken.path) == 0 else { return false }
        let kept = Log.store.attempt("reading what an Undo takes back") {
            try JSONDecoder().decode(T.self, from: Data(contentsOf: taken))
        }
        guard let kept, kept.at.timeIntervalSinceNow > -60 else {
            unlink(taken.path)
            return false
        }
        do { try use(kept) } catch {
            // When a newer one has taken the name, the newer one stays.
            if renamex_np(taken.path, file.path, UInt32(RENAME_EXCL)) != 0 { unlink(taken.path) }
            throw error
        }
        unlink(taken.path)
        return true
    }
    /// Drops what is past its minute. It also runs at start, for what an earlier daemon kept.
    static func sweepDiscards(_ root: URL) {
        let old = Date().timeIntervalSince1970 - 60, discards = discards(root)
        for name in FileManager.default.enumerator(atPath: discards.path)?.allObjects as? [String] ?? [] {
            let path = discards.appendingPathComponent(name).path
            if let at = FileManager.default.modified(path)?.timeIntervalSince1970, at < old { unlink(path) }
        }
    }
    struct Discarded: Kept {
        var at = Date()
        var patch: Data, hunk: Bool
    }
}

/// What an Undo takes back, kept on disk for a minute from `at`.
protocol Kept: Codable, Sendable {
    var at: Date { get }
}
