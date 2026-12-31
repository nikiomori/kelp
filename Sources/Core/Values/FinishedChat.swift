import Foundation

// A chat that works on a goal's task (`TreeTask`) closes by itself with its workspace once the task is merged, unless
// the user stepped in: they began it or wrote in it (`Session.userWrote`), or have it open. `Session.landed` is when
// the task was merged, for a chat that closed and for one that stayed.

extension Session {
    /// When its task got into the base branch, while the chat rests. Its row has a green tick then, and the chat says
    /// so over its field.
    public var finishedAt: Date? { status.isAtWork ? nil : landed }
}

/// Keeps a chat open whose goal's task is merged: it no longer says that it is finished, and never closes by itself.
public struct SessionKeep: InternalMethod {
    public static let name = "session.keep"
    public typealias Result = Done
    public var id: String
    public init(id: String) { self.id = id }
}
