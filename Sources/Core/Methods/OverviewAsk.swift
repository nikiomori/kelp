import Foundation

/// What Agents Overview's row asks the user before Kelp does something of theirs for it: a merge, a pull request's
/// failed checks run again, a chat stopped, a workspace archived. Each question starts with "Allow", so Kelp offers its
/// two answers wherever it shows (`Session.asksPermission`), and says what the user would lose. The cards and the phone
/// read it back and word it their own way.
public enum OverviewAsk: Equatable, Sendable {
    case merge(MergeAsk)
    /// `what` is the pull request and the checks that failed: "#128 Order emails · unit tests".
    case rerun(project: String, what: String)
    /// `turn` is nil for a chat between turns.
    case stop(project: String, chat: String, turn: Turn?)
    case archive(project: String, branch: String, chats: Int)

    /// The turn a chat is in: how long it has run, and the lines it changed so far.
    public struct Turn: Equatable, Sendable {
        public let minutes: Int, added: Int, removed: Int
        public init(minutes: Int, added: Int, removed: Int) {
            (self.minutes, self.added, self.removed) = (minutes, added, removed)
        }
    }

    public var project: String {
        switch self {
        case .merge(let merge): merge.project
        case .rerun(let project, _), .stop(let project, _, _), .archive(let project, _, _): project
        }
    }

    public var question: String {
        switch self {
        case .merge(let merge):
            return MergeAsk.question(
                project: merge.project, what: merge.what, method: merge.method, passed: merge.passed ?? 0,
                checks: merge.checks ?? 0)
        case .rerun(let project, let what):
            return "Allow re-running the failed checks of \(project) \(Self.line(what))?"
        case .stop(let project, let chat, let turn):
            guard let turn else { return "Allow stopping a chat in \(project): \(Self.line(chat))?" }
            let lines = turn.added + turn.removed == 0 ? "" : " · +\(turn.added) −\(turn.removed)"
            return "Allow stopping a chat in \(project) in the middle of its turn: \(Self.line(chat)) · "
                + "\(turn.minutes) min\(lines)?"
        case .archive(let project, let branch, let chats):
            return "Allow archiving a workspace in \(project): \(Self.line(branch)) · \(chats) "
                + (chats == 1 ? "chat?" : "chats?")
        }
    }

    /// What the answer names (`SessionChoose.run`), so it answers this question alone. A Deny holds for it too, so a
    /// chat's is the same as its turn goes on.
    public var run: String {
        switch self {
        case .merge: MergeAsk.run(question)
        case .stop(let project, let chat, _): "stop/\(project): \(Self.line(chat))"
        case .rerun, .archive: "ask/" + question
        }
    }

    /// Reads a question back. The figures are its last words, so a title that ends the same way can't stand for them.
    public init?(_ question: String) {
        if let merge = MergeAsk(question) {
            self = .merge(merge)
        } else if let match = question.wholeMatch(of: /Allow re-running the failed checks of (.+?) (#\d+ .+)\?/) {
            self = .rerun(project: String(match.1), what: String(match.2))
        } else if let match = question.wholeMatch(
            of: /Allow stopping a chat in (.+?) in the middle of its turn: (.+) · (\d+) min(?: · \+(\d+) −(\d+))?\?/
        ) {
            let turn = Turn(
                minutes: Int(match.3) ?? 0, added: match.4.flatMap { Int($0) } ?? 0,
                removed: match.5.flatMap { Int($0) } ?? 0)
            self = .stop(project: String(match.1), chat: String(match.2), turn: turn)
        } else if let match = question.wholeMatch(of: /Allow stopping a chat in (.+?): (.+)\?/) {
            self = .stop(project: String(match.1), chat: String(match.2), turn: nil)
        } else if let match = question.wholeMatch(
            of: /Allow archiving a workspace in (.+?): (.+) · (\d+) chats?\?/)
        {
            self = .archive(project: String(match.1), branch: String(match.2), chats: Int(match.3) ?? 0)
        } else {
            return nil
        }
    }

    /// A title on one line, whatever was typed or pasted into it.
    static func line(_ title: String) -> String { title.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
