import Core
import Foundation

/// What an agent's chat does with databases now: the ones it worked with this turn, and whether its changes go through
/// without asking (`db.allowAll`). It is kept in kelpd's memory alone, never saved.
public struct AgentDatabases: Codable, Sendable, Equatable, Identifiable {
    public var session: String
    /// The databases it worked with, the latest first.
    public var places: [Place]
    /// Whether the user pressed Allow All in This Chat.
    public var allowsAll: Bool
    public var id: String { session }
    public init(session: String, places: [Place] = [], allowsAll: Bool = false) {
        self.session = session
        self.places = places
        self.allowsAll = allowsAll
    }

    /// One database the chat worked with this turn.
    public struct Place: Codable, Sendable, Equatable {
        public var worktreeId: String, database: String
        /// How many of its statements run now. One that waits for the user's Allow doesn't count.
        public var running: Int
        /// When its last statement began or ended.
        public var at: Date
        /// How many of its statements only read, and how many changed something.
        public var reads: Int, changes: Int
        /// Its last statements (`keptSteps`), the newest first.
        public var steps: [Step]
        public init(
            worktreeId: String, database: String, running: Int = 0, at: Date, reads: Int = 0, changes: Int = 0,
            steps: [Step] = []
        ) {
            self.worktreeId = worktreeId
            self.database = database
            self.running = running
            self.at = at
            self.reads = reads
            self.changes = changes
            self.steps = steps
        }
    }

    /// One statement that ran: what it did, to which table (when its text says) and to how many rows.
    public struct Step: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable, CaseIterable { case reads, changes }
        public var kind: Kind, table: String?, rows: Int?, at: Date
        public init(_ kind: Kind, table: String? = nil, rows: Int? = nil, at: Date) {
            self.kind = kind
            self.table = table
            self.rows = rows
            self.at = at
        }
    }
    public static let keptSteps = 3
}
