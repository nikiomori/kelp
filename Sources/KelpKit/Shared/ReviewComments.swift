import Core
import Observation

/// The comments on each workspace's changes, as the diff and the chats beside it last read them: what one of them
/// changes, the other shows.
@MainActor
@Observable
package final class ReviewComments {
    /// By workspace: every comment, sent and resolved ones too.
    package private(set) var all: [String: [DiffComment]] = [:]
    /// The chats on screen with a message field, by session, and the workspace each is in. A comment waits in it.
    package var fields: [String: String] = [:]

    /// The user's own that wait to be sent. A reviewer agent's are picked in the diff.
    package func own(_ workspace: String) -> [DiffComment] {
        (all[workspace] ?? []).filter { $0.state == .open && $0.author == nil }
    }
    package func hasField(_ workspace: String?) -> Bool { fields.values.contains { $0 == workspace } }

    /// Reads them again; what is known stays when they can't be read.
    @discardableResult package func load(_ workspace: String, in app: AppModel) async -> [DiffComment] {
        if let read = await app.quiet(CommentList(id: workspace)), read != all[workspace] { all[workspace] = read }
        return all[workspace] ?? []
    }
}
