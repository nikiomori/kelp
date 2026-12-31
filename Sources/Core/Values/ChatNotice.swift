import Foundation

/// A line of a chat that neither the user nor the agent wrote: what the agent's program said about the work.
public struct ChatNotice: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A goal was checked and isn't met: `text` says why.
        case goalChecked
        /// After `checks` checks, in `seconds`.
        case goalMet
        /// Work in the background ended: `text` is what it was.
        case finished, failed
        /// Work in the background said something: `text` is what it is, `more` what it said.
        case heard
        /// Another agent, `from`, wrote `text`.
        case message
        /// The conversation was made shorter, from `before` tokens to `after`. `more` is what is left of it.
        case compacted
        /// The turn goes on with the model `text` and not `from`, which was too `busy` or wouldn't do.
        case model
        /// The user answered the agent's question `text` with `answer`. `more` is what there was to pick from.
        case answered
        /// The user allowed what `text` asked (`Session.summary`), or the command it is.
        case allowed
        /// The user denied it.
        case denied
        /// The agent's program said `text` in its terminal, or warned of it.
        case said, warned
        /// What the chat is about: `text`, which the agent's program wrote for someone who was away.
        case recap
        /// A request to the model failed, `times` times in a row or in one turn. `text` says why, the last time.
        case requestFailed
    }
    public var kind: Kind
    public var text: String?, from: String?
    /// The first letters of an id, where `from` has one: a chat's, or a task tree's.
    public var fromId: String?
    /// What it unfolds to.
    public var more: String?
    public var answer: String?
    public var before: Int?, after: Int?, checks: Int?, seconds: Double?, busy: Bool?, times: Int?
    public init(_ kind: Kind, _ text: String? = nil, from: String? = nil, more: String? = nil) {
        self.kind = kind
        self.text = text
        self.from = from
        self.more = more
    }

    /// In English, for who reads the turn's text alone.
    public var words: String {
        let text = text ?? ""
        return switch kind {
        case .goalChecked: "Goal checked: not met yet. \(text)"
        case .goalMet: "Goal met"
        case .finished: "Finished in the background: \(text)"
        case .failed: "Failed in the background: \(text)"
        case .heard: "From the background: \(text)"
        case .message: "\(from ?? "Another agent"): \(text)"
        case .compacted: "Conversation compacted"
        case .model: "This turn goes on with \(text)"
        case .answered: "\(text) \(answer ?? "")"
        case .allowed: "Allowed: \(text)"
        case .denied: "Denied: \(text)"
        case .said, .warned: text
        case .recap: "Recap: \(text)"
        case .requestFailed: "Request failed: \(text)"
        }
    }
}
