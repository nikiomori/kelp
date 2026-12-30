import Foundation

/// Answers the menu on screen with `answer`: allow, deny, session (allow and stop asking for what the session's
/// `allowsForSession` says, in this chat only), or one of the session's `choices` by its label. Returns
/// false when there is no menu. `question` is what the answer was given to (the session's summary that a banner
/// showed), and the call also returns false once the agent asks something else, or several things at once. `run` is
/// the database run (`DatabaseRun.id`) whose change was shown: the answer goes to that change's question alone.
public struct SessionChoose: RPCMethod {
    public static let name = "session.choose"
    public typealias Result = Bool
    public var id: String, answer: String, question: String?, run: String?
    /// Which question that was (`Session.questionId`): a newer one can have the same text.
    public var questionId: String?
    /// The whole command (`Session.asksWhole`), from a card that showed all of it: without it, a question cut short is
    /// answered in the agent alone.
    public var whole: String?
    /// The user's own words come next (`SessionSend`), so a No doesn't end the agent's turn.
    public var wordsFollow: Bool?
    public init(
        id: String, answer: String, question: String? = nil, run: String? = nil, questionId: String? = nil,
        whole: String? = nil
    ) {
        (self.questionId, self.whole) = (questionId, whole)
        self.id = id
        self.answer = answer
        self.question = question
        self.run = run
    }
    /// The answer to what `session` asks, as its row was when it was shown. `whole`: the command, if all of it was.
    public init(_ answer: String, to session: Session, whole: String? = nil) {
        self.init(
            id: session.id, answer: answer, question: session.summary, questionId: session.questionId, whole: whole)
    }
}
/// The hook for a permission question (Claude Code's PermissionRequest) waits here for Allow or Deny given in Kelp.
/// It answers "allow", "deny" or "stop" (denied, and the turn is over), or nil once the question was answered in the
/// terminal or ten minutes passed. The agent's own menu stays on screen meanwhile (Claude Code shows it while the hook
/// runs), so the terminal can answer too.
public struct SessionPermissionWait: InternalMethod {
    public static let name = "session.permissionWait"
    public typealias Result = String?
    public static var timeout: TimeInterval? { 620 }
    public var id: String
    /// The system uptime of the PermissionRequest hook this wait belongs to.
    public var at: TimeInterval?
    public init(id: String, at: TimeInterval? = nil) {
        self.id = id
        self.at = at
    }
}

extension SessionPermissionWait {
    /// What the agent is told of the user's no.
    public static let denied = "Denied in Kelp"

    /// Returns the PermissionRequest hook's decision for Kelp's answer: allow, deny, "stop", which denies and ends the
    /// turn, or "session", which allows and hands back the agent's own offers to stop asking
    /// (`permission_suggestions`), each kept for this session only, whatever settings file it named. Anything else
    /// denies.
    /// The answers to an agent's questions (`encoded`) allow its dialog with `input`, what it asked, answered. A yes to
    /// Claude Code's plan (`tool`) hands the plan back: without it, it asks again in its own menu.
    public static func decision(
        _ answer: String, offers: [JSONValue]?, tool: String? = nil, input: JSONValue? = nil
    ) throws -> String {
        if answer.hasPrefix("{") {
            guard case .object(var fields)? = input else { return #"{"behavior":"deny","message":"Not answered"}"# }
            fields["answers"] = try JSONDecoder().decode(JSONValue.self, from: Data(answer.utf8))
            return try json(["behavior": .string("allow"), "updatedInput": .object(fields)])
        }
        switch answer {
        case "allow":
            guard tool == PlanAsk.tool, let input else { return #"{"behavior":"allow"}"# }
            return try json(["behavior": .string("allow"), "updatedInput": input])
        case "session":
            let kept = (offers ?? []).map { offer -> JSONValue in
                guard case .object(var fields) = offer else { return offer }
                fields["destination"] = .string("session")
                return .object(fields)
            }
            return try json(["behavior": .string("allow"), "updatedPermissions": .array(kept)])
        case "stop": return #"{"behavior":"deny","interrupt":true,"message":"\#(denied)"}"#
        default: return #"{"behavior":"deny","message":"\#(denied)"}"#
        }
    }

    /// The answers as the waiting hook gets them: each question's words, and its answers joined as Claude Code does.
    public static func encoded(_ answers: [String: [String]]) throws -> String {
        try json(answers.mapValues { .string($0.joined(separator: ", ")) })
    }

    private static func json(_ fields: [String: JSONValue]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(JSONValue.object(fields)), as: UTF8.self)
    }
}
