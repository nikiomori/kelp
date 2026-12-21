import Core
import Foundation
import GitKit

/// A git step taken with Kelp's buttons, kept for a minute so `git.undoStep` can take it back. Undo never throws work
/// away, and works only while nothing has moved since.
struct GitStep: Kept {
    enum Kind: String, Codable { case commit, pick, branch, checkout, stash }
    var at = Date()
    var kind: Kind
    /// HEAD before the step; for a stash, the stash it made.
    var before: String
    /// HEAD after the step; for a stash, the stash it made.
    var after: String
    /// The branch HEAD was on before, to go back to: nil when it was on no branch.
    var from: String?
    /// The branch the step made, deleted by Undo.
    var made: String?
}

extension SourceControl {
    /// Runs `step` in `path` and, when the caller named it, keeps how to take it back. A step whose Undo couldn't be
    /// kept still happened: its Undo then says there's nothing to undo. Before the first commit there's nothing to go
    /// back to, and after the commit that ends a merge there's no merge to go back to (committing again would make an
    /// ordinary commit), so nothing is kept.
    func undoable<T>(
        _ path: String, _ name: String?, _ kind: GitStep.Kind, made: String? = nil, _ step: () throws -> T
    ) throws -> T {
        guard let name, !Git.isMerging(path, remotes: remotes), let was = try Git.head(path, remotes: remotes) else {
            return try step()
        }
        let from = try branch(path)
        let result = try step()
        keepStep(path, name) {
            try Git.head(path, remotes: remotes).map {
                GitStep(kind: kind, before: was, after: $0, from: from, made: made)
            }
        }
        return result
    }

    /// Stashes as `Git.stash` does, and keeps the new stash's Undo under `name`.
    func stash(_ path: String, undo name: String?) throws {
        let was = try stashed(path)
        try Git.stash(path, pop: false, remotes: remotes)
        guard let name else { return }
        keepStep(path, name) {
            try stashed(path).flatMap { $0 == was ? nil : GitStep(kind: .stash, before: $0, after: $0) }
        }
    }

    /// Keeps the step `made` says was taken, if any. A failure to keep it is logged: the step itself happened.
    private func keepStep(_ path: String, _ name: String, _ made: () throws -> GitStep?) {
        Log.store.attempt("keeping a git step's Undo") {
            if let step = try made() { try keep(step, folder: path, name: name) }
        }
    }

    /// The newest stash, or nil when there's none.
    func stashed(_ path: String) throws -> String? {
        let hash = try Git.line(
            ["rev-parse", "-q", "--verify", "refs/stash"], cwd: path, ok: [0, 1], remotes: remotes)
        return hash.isEmpty ? nil : hash
    }

    /// The branch checked out, or nil on no branch.
    func branch(_ path: String) throws -> String? {
        let name = try Git.currentBranch(path, remotes: remotes)
        return name == "HEAD" ? nil : name
    }

    /// Takes `step` back in `path`, or says why it can't and changes nothing.
    func takeBack(_ step: GitStep, in path: String) throws {
        let git = { (args: [String]) in try Git.run(args, cwd: path, remotes: remotes) }
        let head = try Git.head(path, remotes: remotes), on = try branch(path)
        switch step.kind {
        case .stash:
            guard try stashed(path) == step.after else {
                throw RPCError.invalidParams("Another stash came since; nothing was undone.")
            }
            try Git.stash(path, pop: true, remotes: remotes)
        case .commit, .pick:
            guard on == step.from else { throw RPCError.invalidParams("You moved on since; nothing was undone.") }
            guard head == step.after else {
                throw RPCError.invalidParams("Other commits came since; nothing was undone.")
            }
            try Git.refusePushed(step.after, in: path, remotes: remotes)
            // A commit's changes come back staged; a cherry-pick or a revert goes.
            try Git.takeBack(
                path, from: step.after, to: step.before, staged: step.kind == .commit, remotes: remotes)
        case .branch, .checkout:
            guard head == step.after, on == step.made else {
                throw RPCError.invalidParams("You moved on since; nothing was undone.")
            }
            // Limit: a commit made on no branch between the check and the switch is left in the reflog only, as git
            // leaves it on any switch away.
            try git(step.from.map { ["switch", "-q", $0] } ?? ["switch", "-q", "--detach", step.before])
            if let made = step.made { try drop(made, at: step.after, in: path) }
        }
    }

    /// Deletes the branch a step made, just switched away from. When a commit landed on it at that moment, it stays,
    /// and is checked out again.
    private func drop(_ made: String, at tip: String, in path: String) throws {
        do { try Git.deleteBranch(made, at: tip, in: path, remotes: remotes) } catch {
            let now = try Git.resolve("refs/heads/" + made, cwd: path, remotes: remotes)
            guard let now, now != tip else { throw error }
            try Git.run(["switch", "-q", made], cwd: path, remotes: remotes)
            throw RPCError.invalidParams("You moved on since; nothing was undone.")
        }
    }
}

extension GitUndoStep: Handled {
    func handle(_ scm: SourceControl) throws -> Done {
        let path = try scm.folder(worktreeId)
        guard try scm.take(folder: path, name: undo, { (step: GitStep) in try scm.takeBack(step, in: path) }) else {
            throw RPCError.invalidParams("There's nothing to undo here any more.")
        }
        return Done()
    }
}
