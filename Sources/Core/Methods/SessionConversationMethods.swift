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
        /// Why one that is `failed` never ran: the user said no to it, or its agent left it out.
        public var notRun: NotRun?
        /// The call's own id, and how many pictures it showed the agent. nil when it showed none.
        public var id: String?, pictures: Int?
        /// Nothing came of it yet: it runs, or waits to be allowed.
        public var waits: Bool?
        /// When it began, while nothing came of it.
        public var since: Date?
        /// The agents the call started to do a part of the work.
        public var helpers: [Helper]?
        public enum NotRun: String, Codable, Sendable, CaseIterable { case denied, skipped }
        public init(
            tool: String, detail: String, failed: Bool? = nil, id: String? = nil, pictures: Int? = nil,
            waits: Bool? = nil
        ) {
            self.waits = waits
            self.id = id
            self.pictures = pictures
            self.tool = tool
            self.detail = detail
            self.failed = failed
        }
    }
    /// An agent that a call started, as the conversation's file tells of it. What it did is in a file of its own
    /// (`SessionSubagentJournal`).
    public struct Helper: Codable, Sendable, Equatable, Identifiable {
        /// Its id in its agent's files. The call's until that is told.
        public var id: String
        public var task: String, kind: String?
        public var started: Date, ended: Date?
        public var failed: Bool?
        /// The first line of its report.
        public var report: String?
        public init(id: String, task: String, kind: String? = nil, started: Date) {
            self.id = id
            self.task = task
            self.kind = kind
            self.started = started
        }
    }
    /// An artifact page the agent used, as the Artifacts panel lists it, and what was done on it: that it was changed,
    /// else what came last.
    public struct Page: Codable, Sendable, Equatable {
        public var item: ArtifactItem, doing: SessionPage.Doing
        public init(item: ArtifactItem, doing: SessionPage.Doing) {
            self.item = item
            self.doing = doing
        }
    }
    /// The agent's thinking, and how long it took.
    public struct Thought: Codable, Sendable, Equatable {
        public var text: String, seconds: Double
        public init(text: String, seconds: Double) {
            self.text = text
            self.seconds = seconds
        }
    }
    public struct Turn: Codable, Sendable, Equatable, Identifiable {
        /// Stays the same while the conversation grows, and when more of its start is read.
        public var id: String, role: Role
        /// Markdown from the agent; one line summing up `steps` for what it did.
        public var text: String
        /// When it began, if the file says.
        public var at: Date?
        /// When the last of the agent's words in it were written.
        public var ended: Date?
        /// What the agent thought before it, when its file keeps that.
        public var thought: Thought?
        /// The calls a `did` turn sums up, and the files they changed. A prompt with pictures has one step that holds
        /// them.
        public var steps: [Step]?, files: [SessionTurn.Turn.File]?
        /// The artifact pages a `did` turn used, each once, in the order it reached them.
        public var pages: [Page]?
        /// The agent's turn is what a slash command printed, not words of its own: as it stands, or as Markdown.
        public var printed: Printed?
        /// `text` while the agent waits to be allowed what nothing came of yet: "Wants to edit App.swift".
        public var asking: String?
        /// What `text` and `asking` count, for a reader who says it in another language.
        public var deeds: [ChatDeed]?, askingDeeds: [ChatDeed]?
        /// The user sent it while the agent worked, and the turn goes on after it.
        public var amid: Bool?
        /// The agent ended its turn with these words. Work it left in the background may go on, and wake it. False on
        /// the last of a turn that was stopped, whatever that is.
        public var over: Bool?
        /// The plan whose last step was done by the end of this `did` turn. Of two, the later.
        public var plan: [ChatAims.Phase]?
        /// The `did` turn is what the agent's program said about the work, with no steps.
        public var note: ChatNotice?
        public enum Printed: String, Codable, Sendable, CaseIterable { case plain, markdown }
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
        /// The agent asks something before it starts (whether to trust the folder, a new MCP server) or before it does
        /// what a command says, and what is sent waits until that is answered. Without `turns` when only its terminal
        /// can answer what it asks before the start.
        public var asksFirst: Bool?
        /// What it asks first is a sign-in, which only its terminal does. What is sent meanwhile is held
        /// (`Session.next`).
        public var signIn: Bool?
        /// What the chat runs with.
        public var setup: ChatSetup?
        /// Its goal and its plan.
        public var aims: ChatAims?
        /// What was said and its agent has begun no conversation with yet, oldest first. Only without `turns`.
        public var waiting: [String]?
        public init(
            turns: [Turn], more: Bool, known: Bool, asksFirst: Bool? = nil, signIn: Bool? = nil,
            setup: ChatSetup? = nil
        ) {
            self.asksFirst = asksFirst
            self.signIn = signIn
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
    /// The agent's last message as far as it has shown it, which the file may not hold yet.
    public var saying: String?
    /// The messages before that one, oldest first: the file can be behind by several.
    public var earlier: [String]?
    /// These words were read off the agent's screen: its conversation may write them a little differently.
    public var drawn: Bool?
    /// What the agent thinks, as it comes. Once it is over it stays until the next, for the file may not hold it yet.
    public var thinking: Thinking?
    public struct Thinking: Codable, Sendable, Equatable {
        public var text: String, since: Date
        /// How long it took, once it is over.
        public var seconds: Double?
        /// How many of the messages (`earlier` and `saying`) came after it.
        public var before: Int
        public init(text: String, since: Date, seconds: Double? = nil, before: Int = 0) {
            self.text = text
            self.since = since
            self.seconds = seconds
            self.before = before
        }
    }
    /// The agent's request to the model fails, and it sends it again by itself.
    public var failing: Failing?
    public struct Failing: Codable, Sendable, Equatable {
        /// In the agent's words.
        public var why: String
        /// How many times it failed by now, when the agent counts.
        public var times: Int?
        /// When it is sent again. nil while it is on its way, and for an agent that doesn't say.
        public var again: Date?
        public init(why: String, times: Int? = nil, again: Date? = nil) {
            self.why = why
            self.times = times
            self.again = again
        }
    }
    /// The command the agent itself runs now, not one of its subagents'.
    public var running: Running?
    public struct Running: Codable, Sendable, Equatable {
        public var since: Date
        /// The last lines it printed so far, when its agent writes them down as they come.
        public var lines: [String]?
        public init(since: Date, lines: [String]? = nil) {
            self.since = since
            self.lines = lines
        }
    }
    public init(session: String, version: String, saying: String? = nil, running: Running? = nil) {
        self.session = session
        self.version = version
        self.saying = saying
        self.running = running
    }
}
