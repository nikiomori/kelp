import Core
import Foundation

// The usage.* methods: plan limits per account, and what the agents used, by day, model and project.

/// Returns usage per account: Claude's 5-hour block, today and the week, Codex's limits (cached for a minute unless
/// `force`), and the plan limits that the agents' own /usage screens show.
public struct UsageGet: InternalMethod {
    public static let name = "usage.get"
    /// The tokens and their API price over a span, with dates as seconds since 1970.
    public struct Block: Codable, Sendable, Equatable {
        public var start: Double, end: Double, input: Int, output: Int, cacheWrite: Int, cacheRead: Int, cost: Double,
            models: [String]
        public init(
            start: Double, end: Double, input: Int, output: Int, cacheWrite: Int, cacheRead: Int, cost: Double,
            models: [String]
        ) {
            self.start = start
            self.end = end
            self.input = input
            self.output = output
            self.cacheWrite = cacheWrite
            self.cacheRead = cacheRead
            self.cost = cost
            self.models = models
        }
    }
    public struct Claude: Codable, Sendable, Equatable {
        public var account: String, today: Block, week: Block
        /// The current 5-hour block, if one is running.
        public var block: Block?
        public init(account: String, today: Block, week: Block, block: Block?) {
            self.account = account
            self.today = today
            self.week = week
            self.block = block
        }
    }
    /// Codex's own limits from its latest log line: the percent used, and the resets as seconds since 1970.
    public struct Codex: Codable, Sendable, Equatable {
        public var observedAt: Double, primaryUsedPercent: Double?, primaryResetsAt: Double?,
            secondaryUsedPercent: Double?, secondaryResetsAt: Double?
        /// Each window's length as Codex states it. An older Codex gives nil, and then the first window is 5 hours
        /// and the second a week.
        public var primaryWindowMinutes: Double?, secondaryWindowMinutes: Double?
        public init(
            observedAt: Double, primaryUsedPercent: Double?, primaryResetsAt: Double?, secondaryUsedPercent: Double?,
            secondaryResetsAt: Double?,
            primaryWindowMinutes: Double? = nil, secondaryWindowMinutes: Double? = nil
        ) {
            self.observedAt = observedAt
            self.primaryUsedPercent = primaryUsedPercent
            self.primaryResetsAt = primaryResetsAt
            self.secondaryUsedPercent = secondaryUsedPercent
            self.secondaryResetsAt = secondaryResetsAt
            self.primaryWindowMinutes = primaryWindowMinutes
            self.secondaryWindowMinutes = secondaryWindowMinutes
        }
        /// Returns the kind of limit a window is, named as the other agents name theirs: "session" (5 hours), "week",
        /// or "month" (the free plan's single window).
        public static func kind(minutes: Double?, primary: Bool) -> String {
            guard let minutes else { return primary ? "session" : "week" }
            return minutes <= 24 * 60 ? "session" : minutes <= 8 * 24 * 60 ? "week" : "month"
        }
    }
    /// One limit as an agent shows it: the kind ("session", "week", "week · Fable"…), the percent used, and when it
    /// resets.
    public struct Limit: Codable, Sendable, Equatable {
        public var kind: String, percent: Double, resets: String?
        /// When a session printed the limit (Claude's percentages from the last 12 hours). nil for a /usage reading.
        public var observedAt: Double?
        /// The requests a limit counted in requests has taken (OpenRouter's free ones today), or nil.
        public var requests: Int?
        public init(
            kind: String, percent: Double, resets: String?, observedAt: Double? = nil, requests: Int? = nil
        ) {
            self.kind = kind
            self.percent = percent
            self.resets = resets
            self.observedAt = observedAt
            self.requests = requests
        }
    }
    /// What an agent without a plan limit spent, in dollars, and how many requests it made (OpenCode, from its own
    /// `opencode stats`).
    public struct Spend: Codable, Sendable, Equatable {
        public var month: Double, today: Double, requests: Int, requestsToday: Int
        /// This month's requests on free models, by provider ("OpenCode Zen", "OpenRouter"), the most first.
        public var free: [Free]
        public struct Free: Codable, Sendable, Equatable {
            public var provider: String, requests: Int
            public init(provider: String, requests: Int) {
                self.provider = provider
                self.requests = requests
            }
        }
        public init(month: Double, today: Double, requests: Int, requestsToday: Int, free: [Free] = []) {
            self.month = month
            self.today = today
            self.requests = requests
            self.requestsToday = requestsToday
            self.free = free
        }
    }
    public struct Result: Codable, Sendable, Equatable {
        public var claude: [Claude], codex: [Codex]
        /// The latest /usage readings and when they were read, keyed by agent id.
        public var plans: [String: [Limit]]?, plansReadAt: [String: Double]?
        public var claudeLimits: [Limit]?
        /// What the agents without a plan limit spent, keyed by agent id. When it was read is in `plansReadAt`.
        public var spend: [String: Spend]?
        public init(
            claude: [Claude], codex: [Codex], plans: [String: [Limit]]? = nil, plansReadAt: [String: Double]? = nil,
            claudeLimits: [Limit]? = nil, spend: [String: Spend]? = nil
        ) {
            self.claude = claude
            self.codex = codex
            self.plans = plans
            self.plansReadAt = plansReadAt
            self.claudeLimits = claudeLimits
            self.spend = spend
        }
    }
    public var force: Bool?
    /// Returns the token totals as last read instead of reading them again, because a scan reads every transcript. It
    /// is set while Kelp's window can't be seen.
    public var cachedTokens: Bool?
    public init(force: Bool? = nil, cachedTokens: Bool? = nil) {
        self.force = force
        self.cachedTokens = cachedTokens
    }
}
/// Returns what each agent used over `days`, read from its own logs on this Mac (Claude Code, Codex, Grok, Kimi Code,
/// Copilot). It is split by day and agent, and by agent, model and project, and priced as the API would price it. Grok
/// is priced as it states itself, and a model with no list price costs 0.
public struct UsageAgents: InternalMethod {
    public static let name = "usage.agents"
    /// The cost and tokens of one model, project or agent (`name`) over the span.
    public struct Group: Codable, Sendable, Equatable {
        public var name: String, cost: Double, tokens: Int
        public init(name: String, cost: Double, tokens: Int) {
            self.name = name
            self.cost = cost
            self.tokens = tokens
        }
    }
    public struct Day: Codable, Sendable, Hashable {
        public var day: String, agent: String, cost: Double, tokens: Int
        public init(day: String, agent: String, cost: Double, tokens: Int) {
            self.day = day
            self.agent = agent
            self.cost = cost
            self.tokens = tokens
        }
    }
    /// One agent over the span: its tokens by kind (`input` leaves out the cache) and its own models and projects.
    public struct Agent: Codable, Sendable, Equatable {
        public var id: String, cost: Double, tokens: Int
        public var input: Int, output: Int, cacheWrite: Int, cacheRead: Int
        public var models: [Group], projects: [Group]
        /// The agent's cost by kind of token, over the models with a list price. nil when none had one.
        public var costs: Costs?
        public init(
            id: String, cost: Double, tokens: Int, input: Int, output: Int, cacheWrite: Int, cacheRead: Int,
            models: [Group], projects: [Group], costs: Costs? = nil
        ) {
            self.id = id
            self.cost = cost
            self.tokens = tokens
            self.input = input
            self.output = output
            self.cacheWrite = cacheWrite
            self.cacheRead = cacheRead
            self.models = models
            self.projects = projects
            self.costs = costs
        }
    }
    /// What each kind of token cost, priced as the API would.
    public struct Costs: Codable, Sendable, Equatable {
        public var input: Double, output: Double, cacheWrite: Double, cacheRead: Double
        public init(input: Double, output: Double, cacheWrite: Double, cacheRead: Double) {
            self.input = input
            self.output = output
            self.cacheWrite = cacheWrite
            self.cacheRead = cacheRead
        }
        /// Both together. Not a `+`: that would compile every file with one again (Package.swift).
        public func plus(_ other: Costs) -> Costs {
            Costs(
                input: input + other.input, output: output + other.output,
                cacheWrite: cacheWrite + other.cacheWrite,
                cacheRead: cacheRead + other.cacheRead)
        }
    }
    /// One conversation over the span: what it used, and what it used since its agent's plan week began.
    public struct Chat: Codable, Sendable, Equatable {
        /// The conversation's id (its log's name) and the agent that had it.
        public var id: String, agent: String
        /// Its title as the agent keeps it, or nil when the agent keeps none.
        public var title: String?
        public var project: String
        /// The Kelp chat that is this conversation, when one is.
        public var session: String?
        public var cost: Double, tokens: Int
        /// What it cost since its agent's week began (`UsageAgents.weeks`), or nil when no week was asked for.
        public var weekCost: Double?
        public init(
            id: String, agent: String, title: String?, project: String, session: String?, cost: Double, tokens: Int,
            weekCost: Double?
        ) {
            self.id = id
            self.agent = agent
            self.title = title
            self.project = project
            self.session = session
            self.cost = cost
            self.tokens = tokens
            self.weekCost = weekCost
        }
    }
    /// What one model, project or chat (`name`; a chat by its `Chat.id`) used on one day ("yyyy-MM-dd").
    public struct Part: Codable, Sendable, Hashable {
        public var day: String, name: String, cost: Double, tokens: Int
        public init(day: String, name: String, cost: Double, tokens: Int) {
            self.day = day
            self.name = name
            self.cost = cost
            self.tokens = tokens
        }
    }
    /// The span's days split by model, by project and by the listed chats, as `days` splits them by agent.
    public struct Parts: Codable, Sendable, Equatable {
        public var models: [Part], projects: [Part], chats: [Part]
        public init(models: [Part], projects: [Part], chats: [Part]) {
            self.models = models
            self.projects = projects
            self.chats = chats
        }
    }
    public struct Result: Codable, Sendable, Equatable {
        /// `days` is by day ("yyyy-MM-dd") and agent id. Agents and groups are sorted most expensive first. `since`
        /// is the start of the first day.
        public var days: [Day], agents: [Agent], models: [Group], projects: [Group],
            since: Double
        /// The agents whose logs are read, in a fixed order (an agent not listed keeps no counts on this Mac), and the
        /// agents whose own figure is used as the cost (the rest are priced from list prices). Nil from a kelpd older
        /// than these fields.
        public var counted: [String]?, ownPrice: [String]?
        /// The same number of days before `since`, by agent (`name` is the agent id). nil beyond the year the logs are
        /// read for.
        public var previous: [Group]?
        /// The span's conversations, most expensive first (the first 100), and what each agent asked about in `weeks`
        /// used in all since its week began (`name` is the agent id). Nil from a kelpd older than these fields.
        public var chats: [Chat]?, weekCosts: [Group]?
        /// The days by model, project and chat. Nil from a kelpd older than this field.
        public var parts: Parts?
        public init(
            days: [Day], agents: [Agent], models: [Group], projects: [Group], since: Double,
            counted: [String]? = nil, ownPrice: [String]? = nil, previous: [Group]? = nil, chats: [Chat]? = nil,
            weekCosts: [Group]? = nil, parts: Parts? = nil
        ) {
            self.days = days
            self.agents = agents
            self.models = models
            self.projects = projects
            self.since = since
            self.counted = counted
            self.ownPrice = ownPrice
            self.previous = previous
            self.chats = chats
            self.weekCosts = weekCosts
            self.parts = parts
        }
    }
    public var days: Int?
    /// Limits the answer to what was used in this project (a name from `projects`).
    public var project: String?
    /// Limits the answer to what this model used (a name from `models`), or this agent (an id from `agents`).
    public var model: String?, agent: String?
    /// When each agent's plan week began (seconds since 1970), by agent id: each chat's `weekCost` counts from there.
    public var weeks: [String: Double]?
    public init(
        days: Int? = nil, project: String? = nil, weeks: [String: Double]? = nil, model: String? = nil,
        agent: String? = nil
    ) {
        self.days = days
        self.project = project
        self.weeks = weeks
        self.model = model
        self.agent = agent
    }
}

/// Returns what went on in a workspace's project, for its start page: each day of the last 53 weeks (Monday first, as a
/// calendar's columns), and the last 30 days in sum. It is read from the agents' logs on this Mac and from the
/// project's git history.
public struct UsageProject: InternalMethod {
    public static let name = "usage.project"
    public struct Day: Codable, Sendable, Equatable {
        /// "yyyy-MM-dd", in local time.
        public var day: String, commits: Int, chats: Int, cost: Double
        public init(day: String, commits: Int, chats: Int, cost: Double) {
            self.day = day
            self.commits = commits
            self.chats = chats
            self.cost = cost
        }
    }
    public struct Result: Codable, Sendable, Equatable {
        /// The Monday the 53 weeks begin on, and the days since on which something went on, oldest first.
        public var since: String, days: [Day]
        /// The last 30 days: the commits, the conversations (one that went on for days counts once), and what each
        /// agent used, most expensive first (`name` is the agent id).
        public var commits: Int, chats: Int, agents: [UsageAgents.Group]
        public init(since: String, days: [Day], commits: Int, chats: Int, agents: [UsageAgents.Group]) {
            self.since = since
            self.days = days
            self.commits = commits
            self.chats = chats
            self.agents = agents
        }
    }
    public var worktreeId: String
    public init(worktreeId: String) { self.worktreeId = worktreeId }
}

/// Returns the plan limits' readings over their windows, as the daemon kept them while `usage.get` read them, so a
/// limit's line through its window outlasts a restart. Keyed by `key(agent, kind)`, oldest reading first.
public struct UsageLimitHistory: InternalMethod {
    public static let name = "usage.limitHistory"
    /// One reading: when it was read (seconds since 1970) and the percent used then.
    public struct Point: Codable, Sendable, Equatable {
        public var at: Double, percent: Double
        public init(at: Double, percent: Double) {
            self.at = at
            self.percent = percent
        }
    }
    public struct Result: Codable, Sendable, Equatable {
        public var limits: [String: [Point]]
        public init(limits: [String: [Point]]) { self.limits = limits }
    }
    public init() {}

    /// The key of an agent's limit of one kind ("session", "week · Fable"…).
    public static func key(_ agent: String, _ kind: String) -> String { agent + "|" + kind }
}
