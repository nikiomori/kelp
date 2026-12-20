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
    /// The instance of the permission shown on the phone. A newer question can have the same text.
    public var questionId: String?
    public init(id: String, answer: String, question: String? = nil, run: String? = nil, questionId: String? = nil) {
        self.questionId = questionId
        self.id = id
        self.answer = answer
        self.question = question
        self.run = run
    }
}
/// The hook for a permission question (Claude Code's PermissionRequest) waits here for Allow or Deny given in Kelp.
/// It answers "allow" or "deny", or nil once the question was answered in the terminal or ten minutes passed. The
/// agent's own menu stays on screen meanwhile (Claude Code shows it while the hook runs), so the terminal can answer
/// too.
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
    /// Returns the PermissionRequest hook's decision for Kelp's answer: allow, deny, or "session", which allows and
    /// hands back the agent's own offers to stop asking (`permission_suggestions`), each kept for this session only,
    /// whatever settings file it named. Anything else denies.
    public static func decision(_ answer: String, offers: [JSONValue]?) -> String {
        switch answer {
        case "allow": return #"{"behavior":"allow"}"#
        case "session":
            let kept = (offers ?? []).map { offer -> JSONValue in
                guard case .object(var fields) = offer else { return offer }
                fields["destination"] = .string("session")
                return .object(fields)
            }
            let decision = JSONValue.object(["behavior": .string("allow"), "updatedPermissions": .array(kept)])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(decision) else { return #"{"behavior":"allow"}"# }
            return String(decoding: data, as: UTF8.self)
        default: return #"{"behavior":"deny","message":"Denied in Kelp"}"#
        }
    }
}
