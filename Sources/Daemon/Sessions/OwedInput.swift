import Foundation
import GRDB

/// Text a session was given and hasn't typed yet: what was sent, and a child's report. When it is for a session that
/// isn't running, or stops running, it waits here and is typed once the session runs again (`LiveSession.giveBack`).
/// Limit: a running session's owed text is in memory, so a crash of the background service loses it.
struct OwedInput: Codable, FetchableRecord, PersistableRecord {
    var id: Int64?
    var session: String, text: String, draft = false, paste = false, report = false
}

extension LiveSession {
    /// Keeps in the store what the session, being paused, was given and hasn't typed, for its wake.
    func keepOwed(in store: Store) {
        Log.session.attempt("keeping what \(snapshot.id) hadn't typed") { try store.owe(takeOwed()) }
    }

    /// Gives the session the input that waited in the store while it didn't run.
    func giveBackOwed(from store: Store) {
        let id = snapshot.id
        giveBack(Log.session.attempt("reading what \(id) hadn't typed") { try store.takeOwed(id) } ?? [])
    }
}
