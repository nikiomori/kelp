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
    public var context: SessionContextWindow.Usage?
    public init(
        model: String? = nil, effort: String? = nil, mode: Mode? = nil, context: SessionContextWindow.Usage? = nil
    ) {
        self.model = model
        self.effort = effort
        self.mode = mode
        self.context = context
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
        /// Without its slash.
        public var name: String, about: String
        /// Not one of the agent's own: the user's, the project's or a plugin's.
        public var skill: Bool
        /// What can follow it ("[name]"), and the other names it goes by.
        public var hint: String?, aliases: [String]?
        public init(
            name: String, about: String, skill: Bool = false, hint: String? = nil, aliases: [String]? = nil
        ) {
            self.hint = hint
            self.aliases = aliases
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

/// Changes one of a resting chat's model, effort or permission mode, for that chat only: Claude Code's on its own
/// screen, another agent's by opening the same conversation again with it. It returns false when that screen didn't do
/// as expected, or the agent didn't come up; the chat then goes on as it was.
public struct SessionTune: InternalMethod {
    public static let name = "session.tune"
    public typealias Result = Bool
    public static var timeout: TimeInterval? { 60 }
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
/// (`Session.earlier`). It returns false when the agent didn't come up; the chat then goes on as it was. Only for
/// agents that fork, on this Mac.
public struct SessionGoBack: InternalMethod {
    public static let name = "session.goBack"
    public typealias Result = Bool
    public static var timeout: TimeInterval? { 120 }   // the agent makes the copy, then starts
    /// The turn the chat ends with then (`SessionForkPoints.Point.id`). nil: nothing said yet.
    public var id: String, after: String?
    /// How many answers leave the chat, and how many files were put back, for the line that names the earlier version.
    public var answers: Int, files: Int
    public init(id: String, after: String?, answers: Int, files: Int) {
        self.id = id
        self.after = after
        self.answers = answers
        self.files = files
    }
}
