import Core
import Observation

/// How often the user gave each agent something to hear now: a message, "Continue", a review, a page. Its chat goes to
/// its end then, from wherever they had scrolled it to.
@MainActor @Observable package final class Given {
    package private(set) var times: [String: Int] = [:]

    /// The daemon took `call`. An answer to a question's card (`SessionAnswer`, `SessionChoose`) moves no page.
    func took(_ call: some RPCMethod) {
        switch call {
        case let message as SessionSend where message.enter != false: times[message.id, default: 0] += 1
        case let review as CommentSend: times[review.session, default: 0] += 1
        default: break
        }
    }
}
