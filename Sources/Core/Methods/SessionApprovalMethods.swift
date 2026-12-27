/// Returns the one tool permission that can be answered now, or null. Use the session's current `worktreeId`.
/// A background client needs the owner's explicit `approvals` grant in that project.
public struct SessionApproval: RPCMethod {
    public static let name = "session.approval"
    public typealias Result = Request?
    public var id: String, worktreeId: String

    public init(id: String, worktreeId: String) {
        self.id = id
        self.worktreeId = worktreeId
    }

    public struct Request: Codable, Sendable, Equatable {
        public var id: String, worktreeId: String, agent: String
        /// The live instance, not a hash of the words: the same tool can ask the same thing twice.
        public var questionId: String
        /// The whole question to display and return unchanged.
        public var question: String
        /// Only for a complete, single-line shell command. Never extract a command from `question`.
        public var command: String?

        public init(
            id: String, worktreeId: String, agent: String, questionId: String, question: String, command: String?
        ) {
            self.id = id
            self.worktreeId = worktreeId
            self.agent = agent
            self.questionId = questionId
            self.question = question
            self.command = command
        }
    }
}

/// Answers exactly one `session.approval` with `allow` or `deny`. False means nothing was delivered. True means
/// the decision reached the waiting hook or terminal, not that the tool completed. Never replay an uncertain write.
public struct SessionDecide: RPCMethod {
    public static let name = "session.decide"
    public typealias Result = Bool
    /// Once only: neither gives the tool or the session a standing permission.
    public enum Answer: String, Codable, Sendable, CaseIterable { case allow, deny }
    public var id: String, worktreeId: String, questionId: String, question: String, answer: Answer

    public init(id: String, worktreeId: String, questionId: String, question: String, answer: Answer) {
        self.id = id
        self.worktreeId = worktreeId
        self.questionId = questionId
        self.question = question
        self.answer = answer
    }
}
