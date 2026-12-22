import Foundation

// session.conversation: a chat as Kelp draws it, read from the file its agent keeps.

/// Returns the end of the conversation of a Claude Code or Codex session: what was asked, what the agent said, and the
/// steps in between with the files they changed. nil when Kelp knows no file of it.
public struct SessionConversation: InternalMethod {
    public static let name = "session.conversation"
    public enum Role: String, Codable, Sendable, CaseIterable {
        /// What the user asked, what the agent did, and what it said.
        case user, did, agent
    }
    /// One tool call: the tool, and the path, command or pattern it was given.
    public struct Step: Codable, Sendable, Equatable {
        public var tool: String, detail: String
        public var failed: Bool?
        /// The call's own id, and how many pictures it showed the agent. nil when it showed none.
        public var id: String?, pictures: Int?
        public init(
            tool: String, detail: String, failed: Bool? = nil, id: String? = nil, pictures: Int? = nil
        ) {
            self.id = id
            self.pictures = pictures
            self.tool = tool
            self.detail = detail
            self.failed = failed
        }
    }
    /// An artifact page the agent used: what opens it (`ArtifactItem.target`), its title, and what was done last.
    public struct Page: Codable, Sendable, Equatable {
        public var target: String, title: String, doing: SessionPage.Doing
        public init(target: String, title: String, doing: SessionPage.Doing) {
            self.target = target
            self.title = title
            self.doing = doing
        }
    }
    public struct Turn: Codable, Sendable, Equatable, Identifiable {
        /// Stays the same while the conversation grows, and when more of its start is read.
        public var id: String, role: Role
        /// Markdown from the agent; one line summing up `steps` for what it did.
        public var text: String
        /// When it began, if the file says.
        public var at: Date?
        /// The calls a `did` turn sums up, and the files they changed.
        public var steps: [Step]?, files: [SessionTurn.Turn.File]?
        /// The artifact pages a `did` turn used, each once, in the order it reached them.
        public var pages: [Page]?
        public init(
            id: String, role: Role, text: String, at: Date? = nil, steps: [Step]? = nil,
            files: [SessionTurn.Turn.File]? = nil, pages: [Page]? = nil
        ) {
            self.pages = pages
            self.id = id
            self.role = role
            self.text = text
            self.at = at
            self.steps = steps
            self.files = files
        }
    }
    public struct Conversation: Codable, Sendable, Equatable {
        /// Oldest first.
        public var turns: [Turn]
        /// The conversation began before the first of `turns`: a bigger `limit` reads more of it.
        public var more: Bool
        /// Whether the file held anything Kelp knows. False for one with nothing said yet, and for a file written in a
        /// form Kelp can't read.
        public var known: Bool
        /// Nothing is said yet, and the agent asks something in its terminal before it starts (whether to trust the
        /// folder, a new MCP server). What is sent waits until that is answered.
        public var asksFirst: Bool?
        /// What the chat runs with.
        public var setup: ChatSetup?
        public init(
            turns: [Turn], more: Bool, known: Bool, asksFirst: Bool? = nil, setup: ChatSetup? = nil
        ) {
            self.asksFirst = asksFirst
            self.setup = setup
            self.turns = turns
            self.more = more
            self.known = known
        }
    }
    public typealias Result = Conversation?
    public var id: String
    /// The most text to return, in bytes (64 KB when nil).
    public var limit: Int?
    public init(id: String, limit: Int? = nil) {
        self.id = id
        self.limit = limit
    }
}

/// A watched chat's conversation changed: `version` is new each time its file is.
public struct ConversationEvent: RPCEvent, Equatable {
    public static let name = "event.conversation"
    public var session: String, version: String
    public init(session: String, version: String) {
        self.session = session
        self.version = version
    }
}
