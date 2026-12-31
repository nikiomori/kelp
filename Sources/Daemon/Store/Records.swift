import Core
import Foundation
import GRDB

// The daemon's records as SQLite rows (Store). Core's models know nothing of the database: the app and the CLI don't
// link GRDB.
extension Repo: FetchableRecord, PersistableRecord { public static let databaseTableName = "repo" }
extension Worktree: FetchableRecord, PersistableRecord { public static let databaseTableName = "worktree" }
extension Session: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "session"
    /// Every field has its column but `failing`: it is over before anyone could read it back.
    public func encode(to container: inout PersistenceContainer) throws {
        struct Whole: Encodable, EncodableRecord {
            let session: Session
            func encode(to encoder: any Encoder) throws { try session.encode(to: encoder) }
        }
        var whole = container
        try Whole(session: self).encode(to: &whole)
        for (column, value) in whole where column != "failing" { container[column] = value }
    }
}
extension DiffComment: FetchableRecord, PersistableRecord { public static let databaseTableName = "diffComment" }
extension SessionTurns.Mark: FetchableRecord, PersistableRecord { public static let databaseTableName = "turn" }
extension JointMerge: FetchableRecord, PersistableRecord { public static let databaseTableName = "jointMerge" }
extension Routine: FetchableRecord, PersistableRecord { public static let databaseTableName = "routine" }
extension Routine.Run: FetchableRecord, PersistableRecord { public static let databaseTableName = "routineRun" }
