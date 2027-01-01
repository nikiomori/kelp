import Core
import Foundation

/// Returns what each piece of work of the last days cost, for Agents Overview: every conversation of the last eight
/// days, split by the branch it was on, so a pull request's cost is all the work on its branch, whichever agent did it.
public struct UsageTasks: InternalMethod {
    public static let name = "usage.tasks"
    /// The first read after an update of Kelp takes every log again, gigabytes of them.
    public static var timeout: TimeInterval? { 600 }
    /// How many days back the work is listed (a plan's week reaches into an eighth), and how far back its cost counts.
    public static let days = 8, counted = 30
    public struct Day: Codable, Sendable, Equatable {
        /// "yyyy-MM-dd", in local time.
        public var day: String, cost: Double
        public init(day: String, cost: Double) {
            self.day = day
            self.cost = cost
        }
    }
    /// What one conversation did on one branch.
    public struct Part: Codable, Sendable, Equatable {
        /// The conversation (its log's name, or its id in the agent's database), and whose it was.
        public var chat: String, agent: String
        /// The Kelp chat that is this conversation, when one is, and the title the agent keeps.
        public var session: String?, title: String?
        /// The project it worked in: its name and, when it is one of Kelp's, its id.
        public var project: String, repo: String?
        /// The branch, or nil on the project's main one and where it isn't known.
        public var branch: String?
        /// Its dearest model, and how many turns it took (0 where the agent's log doesn't say).
        public var model: String, turns: Int
        /// Whether it is paid by use, at the API's price, rather than from a plan. nil when that isn't known.
        public var api: Bool?
        /// What it cost by day at the API's price, or by the agent's own figure, oldest first.
        public var days: [Day]
        public init(
            chat: String, agent: String, session: String? = nil, title: String? = nil, project: String,
            repo: String? = nil, branch: String? = nil, model: String, turns: Int, api: Bool?, days: [Day]
        ) {
            self.chat = chat
            self.agent = agent
            self.session = session
            self.title = title
            self.project = project
            self.repo = repo
            self.branch = branch
            self.model = model
            self.turns = turns
            self.api = api
            self.days = days
        }
    }
    public struct Result: Codable, Sendable, Equatable {
        public var parts: [Part]
        /// When each Kelp chat last had its work committed on its project's main checkout, by session id.
        public var committed: [String: Date]
        public init(parts: [Part], committed: [String: Date]) {
            self.parts = parts
            self.committed = committed
        }
    }
    public init() {}
}
