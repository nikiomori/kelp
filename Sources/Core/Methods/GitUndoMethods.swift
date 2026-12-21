import Foundation

/// Puts back what the last discard in the folder of workspace `id` threw away (a hunk or files). It works within a
/// minute of the discard, and only while the files are as the discard left them.
public struct GitUndoDiscard: InternalMethod {
    public static let name = "git.undoDiscard"
    public typealias Result = Done
    public var id: String
    /// The `undo` name the discard was given, to put back that discard. nil puts back the last discard without a
    /// name.
    public var undo: String?
    public init(id: String, undo: String? = nil) {
        self.id = id
        self.undo = undo
    }
}
/// Takes back the step of workspace `worktreeId` that was given the name `undo`: a commit or an amend (its changes
/// come back staged), a cherry-pick or a revert, a new branch (back to the branch it was made from, and the new one
/// deleted), a checkout of a commit, or a stash (popped). It works within a minute of the step, only while nothing has
/// moved since, and never on what was pushed.
public struct GitUndoStep: InternalMethod {
    public static let name = "git.undoStep"
    public typealias Result = Done
    public var worktreeId: String, undo: String
    public init(worktreeId: String, undo: String) {
        self.worktreeId = worktreeId
        self.undo = undo
    }
}
