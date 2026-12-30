import Foundation

/// Returns the status changes of every session that changed since `since`, oldest first, read from the trail the daemon
/// keeps beside each session's history (`session.trail`). The Agents Overview draws each chat's day from them and sums
/// the week. A session lists the status it had at `since` as its first change, at `since`; one with no change since
/// then isn't listed.
public struct SessionHistory: InternalMethod {
    public static let name = "session.history"
    public struct Change: Codable, Sendable, Equatable {
        public var at: Date
        public var status: AgentStatus
        public init(at: Date, status: AgentStatus) {
            self.at = at
            self.status = status
        }
    }
    public struct Entry: Codable, Sendable, Equatable {
        public var session: String
        public var changes: [Change]
        public init(session: String, changes: [Change]) {
            self.session = session
            self.changes = changes
        }
    }
    public typealias Result = [Entry]
    public var since: Date
    public init(since: Date) { self.since = since }
}

/// Sends what the user typed to the chat Agents Overview talks through, started if none runs, and returns that chat.
/// It is refused while the user hasn't turned the talking on (`SettingKeys.overviewTalk`), and to agents.
public struct OverviewSend: RPCMethod, StartsSized {
    public static let name = "overview.send"
    public typealias Result = Session
    public var text: String
    public var cols: Int?, rows: Int?
    public init(text: String) { self.text = text }
}

/// Returns the file where the user writes what Agents Overview's agent should know ("reviews go to Codex"), made if it
/// isn't there.
public struct OverviewNotes: InternalMethod {
    public static let name = "overview.notes"
    public typealias Result = String
    public init() {}
}

/// Returns what the manager knows about a project (`ProjectNotes`), with the file it is in. `changed` is nil while
/// nobody has written anything there.
public struct ProjectPage: RPCMethod {
    public static let name = "overview.page"
    public struct Result: Codable, Sendable, Equatable {
        public var path: String, text: String, changed: Date?
        public init(path: String, text: String, changed: Date? = nil) {
            (self.path, self.text, self.changed) = (path, text, changed)
        }
    }
    public var repoId: String
    public init(repoId: String) { self.repoId = repoId }
}

/// Writes on that page. What the manager found out takes the place of what stood in its part, and `told`, what the user
/// said about the project, is added to what they said before. With nothing to write, the file is made if it isn't
/// there.
public struct ProjectKnow: RPCMethod {
    public static let name = "overview.know"
    public typealias Result = ProjectPage.Result
    public var repoId: String, what: String?, places: [String]?, lands: [String]?, told: String?
    public init(
        repoId: String, what: String? = nil, places: [String]? = nil, lands: [String]? = nil, told: String? = nil
    ) {
        (self.repoId, self.what, self.places, self.lands, self.told) = (repoId, what, places, lands, told)
    }
}
