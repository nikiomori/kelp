import Foundation

/// Holds `add` until the agent's turn ends, then types it as `session.send` does, or takes back the held message
/// `take`. Returns false when `take` is no longer held, because it went in or was taken already.
public struct SessionNext: InternalMethod {
    public static let name = "session.next"
    public typealias Result = Bool
    public var id: String, add: String?, take: String?
    /// As `SessionSend.pasted`, of `add`.
    public var pasted: [String]?
    public init(id: String, add: String? = nil, take: String? = nil, pasted: [String]? = nil) {
        self.id = id
        self.add = add
        self.take = take
        self.pasted = pasted
    }
}

/// One question of an agent's dialog (Claude Code's AskUserQuestion).
public struct SessionQuestion: Codable, Sendable, Equatable {
    public struct Option: Codable, Sendable, Equatable {
        /// The answer's words, and what it means ("" if unsaid).
        public var label: String, about: String
        public init(label: String, about: String = "") {
            self.label = label
            self.about = about
        }
    }
    public var question: String, options: [Option]
    /// It takes more than one answer.
    public var several: Bool
    public init(question: String, options: [Option], several: Bool = false) {
        self.question = question
        self.options = options
        self.several = several
    }
}

/// Answers every question of the dialog on screen (`Session.questions`) at once, through the hook that waits for it.
/// `answers` holds, by the question's words, the labels picked or words of the user's own. Returns false, with nothing
/// answered, when the agent asks something else by now or no hook waits.
public struct SessionAnswer: InternalMethod {
    public static let name = "session.answer"
    public typealias Result = Bool
    public var id: String, answers: [String: [String]]
    public init(id: String, answers: [String: [String]]) {
        self.id = id
        self.answers = answers
    }
}
