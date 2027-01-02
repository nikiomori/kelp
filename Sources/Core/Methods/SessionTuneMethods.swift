import Foundation

// What a chat runs with, for the line under the chat view's field: its model, effort and permission mode, what they can
// be changed to, and the change itself.

/// What an agent's chat runs with now, as far as its file and its screen say.
public struct ChatSetup: Codable, Sendable, Equatable {
    /// How much the agent does without asking, as Claude Code names its modes. Another agent's mode that does the same
    /// goes by the same case, and the app says it in that agent's own words.
    public enum Mode: String, Codable, Sendable, CaseIterable {
        case manual, acceptEdits, plan, auto, bypassPermissions, dontAsk
    }
    /// The model as the agent writes it: an id ("claude-opus-5-6", "gpt-5.6-terra") or its name ("Opus 5.6").
    public var model: String?
    /// The agent's own word for it (low, medium, high…).
    public var effort: String?
    public var mode: Mode?
    /// The name of a mode that is none of those: one the user made.
    public var modeName: String?
    public var context: SessionContextWindow.Usage?
    /// The agent takes another model, effort or mode while it runs, and has said which there are.
    public var takes: Bool?
    /// What was picked and goes with the next message.
    public var next: ChatChoice?
    /// When the answer that says so was asked for, by a message or a tool's result, or when pi's effort was set. Never
    /// sent.
    public var asked: Date?
    private enum CodingKeys: CodingKey { case model, effort, mode, modeName, context, takes, next }
    public init(
        model: String? = nil, effort: String? = nil, mode: Mode? = nil, context: SessionContextWindow.Usage? = nil
    ) {
        self.model = model
        self.effort = effort
        self.mode = mode
        self.context = context
    }
}

/// What was chosen for a chat in it, for that chat only, and when. Claude Code runs with it already; an agent that is
/// opened again with it (`AgentTuning`) does once it rests.
public struct ChatChoice: Codable, Sendable, Equatable {
    public var model: String?, effort: String?, mode: ChatSetup.Mode?, at: Date
    public init(model: String?, effort: String?, mode: ChatSetup.Mode? = nil, at: Date = Date()) {
        self.model = model
        self.effort = effort
        self.mode = mode
        self.at = at
    }

    /// `change`, with what was chosen `before` it and is still to come.
    public init(_ change: SessionTune, after before: ChatChoice?) {
        self.init(
            model: change.model ?? before?.model, effort: change.effort ?? before?.effort,
            mode: change.mode ?? before?.mode)
    }
}

extension ChatSetup {
    /// Whether an answer asked for after `choice` was made says what it ran with.
    public func answers(_ choice: ChatChoice) -> Bool { asked.map { $0 > choice.at } ?? false }

    /// Puts `choice` over what the file says, until such an answer.
    public mutating func follow(_ choice: ChatChoice?) {
        guard let choice, !answers(choice) else { return }
        model = choice.model ?? model
        effort = choice.effort ?? effort
        mode = choice.mode ?? mode
    }
}

/// Returns what the agent of a chat offers there: the models, efforts and modes `session.tune` changes it to, and its
/// slash commands and skills. The agent itself is asked, so this can take seconds. All are empty for an agent Kelp
/// can't ask, and for one on a host.
public struct SessionOffers: InternalMethod {
    public static let name = "session.offers"
    public struct Model: Codable, Sendable, Equatable {
        /// What `session.tune` takes ("opus"), and what it's called ("Opus 5.6").
        public var id: String, name: String
        public var efforts: [String]
        public init(id: String, name: String, efforts: [String]) {
            self.id = id
            self.name = name
            self.efforts = efforts
        }
    }
    public struct Command: Codable, Sendable, Equatable {
        /// Without its slash. One an agent calls by another sign keeps that ("$tidy").
        public var name: String, about: String
        /// A skill, or for Claude Code any that isn't its own: the user's, the project's or a plugin's.
        public var skill: Bool
        /// What can follow it ("[name]"), and the other names it goes by.
        public var hint: String?, aliases: [String]?
        /// The agent takes it anywhere in a message, not only at its start.
        public var anywhere: Bool?
        public init(
            name: String, about: String, skill: Bool = false, hint: String? = nil, aliases: [String]? = nil,
            anywhere: Bool? = nil
        ) {
            self.hint = hint
            self.aliases = aliases
            self.anywhere = anywhere
            self.name = name
            self.about = about
            self.skill = skill
        }
    }
    public struct Offers: Codable, Sendable, Equatable {
        public var models: [Model], modes: [ChatSetup.Mode], commands: [Command]
        public init(models: [Model] = [], modes: [ChatSetup.Mode] = [], commands: [Command] = []) {
            self.models = models
            self.modes = modes
            self.commands = commands
        }
    }
    public typealias Result = Offers
    public var id: String
    public init(id: String) { self.id = id }
}

/// Returns the commands and skills that the user and the project keep for the agent of a chat, the one it takes first
/// of two with one name. They are read from the agent's folders, with no program started, so it's quick. Empty for
/// Claude Code, which says them itself (`session.offers`), and for an agent on a host.
public struct SessionOwnCommands: InternalMethod {
    public static let name = "session.ownCommands"
    public typealias Result = [SessionOffers.Command]
    public var id: String
    public init(id: String) { self.id = id }
}

/// Changes one of a chat's model, effort or permission mode, for that chat only: Claude Code's on its own screen, also
/// while it works, OpenCode's and Kilo's by Kelp's plugin in them (`ChatSetup.takes`), and another agent's by opening
/// the same conversation again with it, once its turn is over. The call waits for that. It returns false when that
/// screen or plugin didn't do as expected, or the agent didn't come up, and fails with what the agent said of it
/// (`RPCError.notStarted`); the chat then goes on as it was. It fails with `.halfTyped` or `.stillRuns` for a chat that
/// would lose that.
public struct SessionTune: InternalMethod {
    public static let name = "session.tune"
    public typealias Result = Bool
    public static var timeout: TimeInterval? { nil }   // a turn takes as long as it takes
    public var id: String, model: String?, effort: String?, mode: ChatSetup.Mode?
    public init(id: String, model: String? = nil, effort: String? = nil, mode: ChatSetup.Mode? = nil) {
        self.id = id
        self.model = model
        self.effort = effort
        self.mode = mode
    }
}

/// Takes a resting chat back to the end of an earlier turn, for a changed message to be sent next: the agent is opened
/// again under the same id, in a copy of its conversation that ends there. The one it leaves is kept
/// (`Session.earlier`). It returns false when the agent didn't come up, and fails with what the agent said of it
/// (`RPCError.notStarted`); the chat then goes on as it was. Only for agents that fork, on this Mac.
public struct SessionGoBack: InternalMethod {
    public static let name = "session.goBack"
    public typealias Result = Bool
    public static var timeout: TimeInterval? { 120 }   // the agent makes the copy, then starts
    /// The turn the chat ends with then (`SessionForkPoints.Point.id`). nil: nothing said yet.
    public var id: String, after: String?
    /// How many answers leave the chat, and how many files are put back, for the line that names the earlier version.
    public var answers: Int, files: Int
    /// The turn whose files go back with the chat (`SessionTurnUndo.turn`), and which of its databases. They go back
    /// last, so a chat that can't go back leaves them as they are. When they can't, the chat is back all the same.
    public var undo: String?, databases: [String]?
    /// The folder's state the user saw (`SessionTurnUndo.state`). The files go back only while it is still at that: it
    /// takes the agent a while to come up in the copy, and what the user saves meanwhile isn't undone.
    public var state: String?
    /// What the agent left running that the user was told ends with it (`Session.background`). Something else that runs
    /// keeps the chat from going back.
    public var ends: [String]?
    public init(
        id: String, after: String?, answers: Int, files: Int, undo: String? = nil, databases: [String]? = nil,
        state: String? = nil, ends: [String]? = nil
    ) {
        self.id = id
        self.after = after
        self.answers = answers
        self.files = files
        self.undo = undo
        self.databases = databases
        self.state = state
        self.ends = ends
    }
}

/// Asks about a chat beside its work: a copy of its conversation answers, without tools, and the chat never hears of
/// it. The words come as `AsideEvent`s while they are said. Only for agents that fork, on this Mac.
public struct SessionAside: InternalMethod {
    public static let name = "session.aside"
    public struct Answer: Codable, Sendable, Equatable {
        public var text: String
        /// The copy's conversation: to ask more in, or to open as a chat (`SessionFork.earlier`).
        public var conversation: String
        public init(text: String, conversation: String) {
            self.text = text
            self.conversation = conversation
        }
    }
    public typealias Result = Answer
    public static var timeout: TimeInterval? { 330 }
    /// The caller's own name for the question: its events carry it, and `SessionAsideStop` takes it.
    public var id: String, ask: String, question: String
    /// The words of the chat it is about.
    public var quote: String?
    /// The conversation an earlier answer came from, to go on in it.
    public var conversation: String?
    public init(id: String, ask: String, question: String, quote: String? = nil, conversation: String? = nil) {
        self.id = id
        self.ask = ask
        self.question = question
        self.quote = quote
        self.conversation = conversation
    }
}

/// Stops a question asked aside.
public struct SessionAsideStop: InternalMethod {
    public static let name = "session.asideStop"
    public typealias Result = Done
    public var ask: String
    public init(ask: String) { self.ask = ask }
}

/// Asks the one who speaks for an agent in a spoken call what to do and say about what just `happened`: a small, fast
/// model of the agent's own, kept running through the call, which has only what it was told in it. Its words come as
/// `AsideEvent`s while they are written. A newer question takes the place of one still being answered.
public struct SessionSpeak: InternalMethod {
    public static let name = "session.speak"
    public typealias Result = String
    public static var timeout: TimeInterval? { 30 }
    public var id: String, ask: String, happened: String
    /// The call so far, for a model that starts anew in the middle of it.
    public var before: String
    public init(id: String, ask: String, happened: String, before: String = "") {
        (self.id, self.ask, self.happened, self.before) = (id, ask, happened, before)
    }
}

/// The call is over.
public struct SessionHangUp: InternalMethod {
    public static let name = "session.hangUp"
    public typealias Result = Done
    public var id: String
    public init(id: String) { self.id = id }
}

/// All that is said so far to a question asked aside, sent to the connection that asked.
public struct AsideEvent: RPCEvent, Equatable {
    public static let name = "event.aside"
    public var ask: String, text: String
    public init(ask: String, text: String) {
        self.ask = ask
        self.text = text
    }
}
