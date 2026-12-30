import Core
import Foundation
import GitKit

/// A task that lands by itself: its agent has it tested, and what passed is pushed to the base branch.
/// Limit: the agent names the command and says that it passed. Kelp makes sure of what was tested, not of how.
extension TreeMain: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: session) }
    func handle(_ follows: PRFollows) throws -> Result { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> Result {
        guard let (tree, task) = try trees.task(of: session) else {
            throw RPCError.refused("This chat works on no task of a goal.")
        }
        guard task.lands == .main, [.working, .stuck].contains(task.state) else {
            throw RPCError.refused("The user wants to see this one first: push your branch and open a pull request.")
        }
        guard let repo = trees.project(tree.project(of: task)),
            let place = try task.worktreeId.flatMap({ try trees.store.worktree($0) })
        else { throw RPCError.refused("Its project isn't in Kelp.") }
        let base = repo.baseBranch
        switch try Git.land(place.path, into: base, tested: tested, remotes: trees.forges.remotes) {
        case .untested(let commit): return Result(base: base, commit: commit)
        case .conflicts(let files): return Result(base: base, conflicts: files)
        case .landed(let commit):
            // The task is over once its agent is: it still says what it did, and its chat closes after that.
            _ = try trees.change(tree.id) { $0.move(task.id) { $0.landed = commit } }
            return Result(base: base, commit: commit, isIn: true)
        }
    }
}
