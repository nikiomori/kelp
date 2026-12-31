import Foundation

// The session.turn* methods: what an agent's turns changed, and undoing or redoing a turn.

/// Returns {turn, hasBase}: the files the session's last turn changed and how long it took. null when the session
/// isn't running.
public struct SessionTurn: RPCMethod {
    public static let name = "session.turn"
    public var id: String
    public init(id: String) { self.id = id }
    /// One turn of the agent: what it had changed by the time it stopped, and how long it worked.
    public struct Turn: Codable, Sendable, Equatable {
        public struct File: Codable, Sendable, Equatable {
            public var path: String, added: Int, removed: Int
            public init(path: String, added: Int, removed: Int) {
                self.path = path
                self.added = added
                self.removed = removed
            }
        }
        public var files: [File], seconds: Double
        public init(files: [File], seconds: Double) {
            self.files = files
            self.seconds = seconds
        }
    }
    public struct Info: Codable, Sendable, Equatable {
        public var turn: Turn?, hasBase: Bool
        public init(turn: Turn?, hasBase: Bool) {
            self.turn = turn
            self.hasBase = hasBase
        }
    }
    public typealias Result = Info?
}
/// Returns the session's last 20 turns, newest first, each with how the folder was when the turn began and the prompt
/// that started it. Empty for a remote project, where no snapshots are taken. A turn that began or ended just now is
/// waited for: its snapshot takes a moment.
public struct SessionTurns: RPCMethod {
    public static let name = "session.turns"
    /// How many are kept.
    public static let most = 20
    public typealias Result = [Mark]
    public var id: String
    public init(id: String) { self.id = id }
    /// The start of a turn. `tree` is the folder as it was then (a snapshot in the project's git, which git's cleanup
    /// may remove after two weeks), and `head` is the folder's HEAD then. `endTree` is the folder as the turn left it,
    /// a snapshot too: nil while the turn runs, or when Kelp wasn't running as it ended. `databases` is nil then too,
    /// and else says whether the turn changed a database, or may have. `undone` is the turn whose undo put its files
    /// back, itself or an earlier one, until that is redone.
    public struct Mark: Codable, Sendable, Equatable, Identifiable {
        public var id: String, session: String, tree: String, head: String?, folder: String, prompt: String, at: Date
        public var endTree: String?, databases: Bool?, undone: String?
        public init(
            id: String = UUID().uuidString, session: String, tree: String, head: String?, folder: String,
            prompt: String,
            at: Date = Date(), endTree: String? = nil, databases: Bool? = nil
        ) {
            self.id = id
            self.session = session
            self.tree = tree
            self.head = head
            self.folder = folder
            self.prompt = prompt
            self.at = at
            self.endTree = endTree
            self.databases = databases
        }
    }
}

/// Undoes one of the agent's turns by putting the folder back as it was when `turn` began. Without `apply`, it returns
/// what would go back and the folder's state now; given a `state` it was looked at in before, it fails when something
/// changed since. With `apply`, it undoes only while the folder is still at that `state`, and returns the state
/// afterwards (for `session.turnRedo`). It is refused while the agent works, when there are commits since the turn
/// began, and when another agent may have changed something in the folder since then. `.env` files stay as they are.
/// The databases the turn changed (`Plan.databases`) go back with the files. With `apply`, `databases` names those the
/// sheet listed (their `Plan.databases` names): only those go back, so one that changed since isn't put back unasked.
/// nil puts back each the turn changed, as found now.
public struct SessionTurnUndo: RPCMethod {
    public static let name = "session.turnUndo"
    public typealias Result = Plan
    public var id: String, turn: String, apply: Bool?, state: String?, databases: [String]?
    public init(id: String, turn: String, apply: Bool? = nil, state: String? = nil, databases: [String]? = nil) {
        self.id = id
        self.turn = turn
        self.apply = apply
        self.state = state
        self.databases = databases
    }
    public struct Plan: Codable, Sendable, Equatable {
        public var files: [String], state: String
        /// The databases the turn changed that go back with the files: a SQLite or DuckDB file, or a branch's own
        /// Postgres copy, as Kelp kept them when the turn began (or before its first change). nil when there are none.
        public var databases: [Database]?
        public init(files: [String], state: String, databases: [Database]? = nil) {
            self.files = files
            self.state = state
            self.databases = databases
        }
    }
    /// One database the undo puts back: its file's name or its own ("shop.sqlite"), what the turn did to it, as in
    /// "Claude Code changed it 3 times in this turn: 214 rows of orders." (nil when only the project's code changed
    /// it), and why it can't go back, when it can't (someone was connected to the Postgres copy). The files still go.
    public struct Database: Codable, Sendable, Equatable {
        public var name: String, detail: String?, cannot: String?
        public init(name: String, detail: String? = nil, cannot: String? = nil) {
            self.name = name
            self.detail = detail
            self.cannot = cannot
        }
    }
}

/// Takes back the last `session.turnUndo`, putting the folder back as it was before the undo. It works only while the
/// folder is still at `state` (from the Plan the undo answered with). `turn` is the turn that was undone.
public struct SessionTurnRedo: RPCMethod {
    public static let name = "session.turnRedo"
    public typealias Result = Done
    public var id: String, turn: String, state: String
    public init(id: String, turn: String, state: String) {
        self.id = id
        self.turn = turn
        self.state = state
    }
}
