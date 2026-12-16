import Foundation

// session.contextParts: what fills a conversation's context, and what wrote it again after a break.

/// Returns what fills a Claude Code conversation's context since its last compaction. That is the base it starts with
/// (the system prompt, tools, CLAUDE.md and skills of the first request) and the parts after it. The parts are
/// estimated from the transcript and scaled so that base plus parts equals the tokens the last reply counted. nil when
/// that isn't known (other agents, or no reply yet).
public struct SessionContextParts: InternalMethod {
    public static let name = "session.contextParts"
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// What the Read tool returned, by file.
        case files
        /// What Bash and the other tools printed, by command or tool.
        case commands
        /// The agent's replies (and what it wrote with Edit or Write), your messages, and Claude Code's notes to the
        /// agent.
        case conversation
        /// The summary /compact kept of the conversation before it.
        case summary
    }
    public struct Item: Codable, Sendable, Equatable {
        /// A label such as "payment.ts", "npm test" or "its replies", seen `count` times ("npm test ×38", "your 9
        /// messages").
        public var label: String, tokens: Int, count: Int
        public init(label: String, tokens: Int, count: Int = 1) {
            self.label = label
            self.tokens = tokens
            self.count = count
        }
    }
    public struct Part: Codable, Sendable, Equatable {
        public var kind: Kind, tokens: Int
        /// The three biggest items, biggest first. `more` counts the items besides them.
        public var top: [Item], more: Int
        public init(kind: Kind, tokens: Int, top: [Item], more: Int) {
            self.kind = kind
            self.tokens = tokens
            self.top = top
            self.more = more
        }
    }
    public struct Parts: Codable, Sendable, Equatable {
        /// `parts` are in Kind's order, with the empty ones left out.
        public var base: Int, parts: [Part]
        /// The base as the agent itself splits it, when it says (Claude Code's /context).
        public var setup: Setup?
        /// The replies today that wrote the whole context to the cache again after a break. nil when there were none.
        public var rewrites: Rewrites?
        public init(base: Int, parts: [Part], setup: Setup? = nil, rewrites: Rewrites? = nil) {
            self.base = base
            self.parts = parts
            self.setup = setup
            self.rewrites = rewrites
        }
    }
    /// The replies that came after a break longer than the cache kept the conversation (five minutes, or an hour), so
    /// they wrote it all to the cache again at the write price: when each came (seconds since 1970), and the tokens
    /// they wrote.
    public struct Rewrites: Codable, Sendable, Equatable {
        public var times: [Double], tokens: Int
        public init(times: [Double], tokens: Int) {
            self.times = times
            self.tokens = tokens
        }
    }
    /// What every request starts with, as Claude Code's /context counts it: system prompt, tools, MCP, memory files,
    /// skills… (`parts`, in /context's order, summing to the base). Some groups list their biggest items
    /// ("CLAUDE.md 4k").
    public struct Setup: Codable, Sendable, Equatable {
        public struct Group: Codable, Sendable, Equatable {
            /// The group's name as Claude Code gives it: "System prompt", "Memory files".
            public var label: String, tokens: Int
            public var top: [Item], more: Int
            public init(label: String, tokens: Int, top: [Item] = [], more: Int = 0) {
                self.label = label
                self.tokens = tokens
                self.top = top
                self.more = more
            }
        }
        public var parts: [Group]
        /// Tools that Claude Code loads only when one is used ("MCP tools (deferred)"), so they aren't in the
        /// context.
        public var deferred: [Item]
        /// The tokens kept free for compacting. The conversation compacts by itself before it reaches them.
        public var buffer: Int
        public init(parts: [Group], deferred: [Item] = [], buffer: Int = 0) {
            self.parts = parts
            self.deferred = deferred
            self.buffer = buffer
        }
    }
    public typealias Result = Parts?
    public var id: String
    public init(id: String) { self.id = id }
}
