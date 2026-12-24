import Core
import DesignKit
import Foundation

/// How every card words what Agents Overview asks for (`OverviewAsk`): a question, what the user would lose by a yes,
/// and a button that says what it does.
extension OverviewAsk {
    var title: String {
        switch self {
        case .merge: String(localized: "Merge this pull request?")
        case .rerun: String(localized: "Run the failed checks again?")
        case .stop: String(localized: "Stop this chat?")
        case .archive: String(localized: "Archive this workspace?")
        }
    }

    /// The sentence after the title.
    var note: String? {
        switch self {
        case .merge(let merge): Self.checks(merge) + "."
        case .stop(_, _, .some): String(localized: "It is in the middle of a turn.")
        case .archive: String(localized: "Its branch is merged and nothing is uncommitted.")
        case .rerun, .stop: nil
        }
    }

    static func checks(_ merge: MergeAsk) -> String {
        guard let passed = merge.passed, let all = merge.checks else { return String(localized: "No checks") }
        return String(localized: "\(passed) of \(all) checks passed")
    }

    /// What it is about, beside its project's name.
    var what: String {
        switch self {
        case .merge(let merge): return merge.what
        case .rerun(_, let what): return what
        case .stop(_, let chat, let turn):
            let time = turn.flatMap { $0.minutes > 0 ? shortSpan(Double($0.minutes) * 60) : nil }
            let lines = turn.flatMap { $0.added + $0.removed > 0 ? "+\($0.added) −\($0.removed)" : nil }
            return [chat, time, lines].compactMap { $0 }.joined(separator: " · ")
        case .archive(_, let branch, let chats): return branch + " · " + String(localized: "\(chats) chats")
        }
    }

    /// The same where no project's name is beside it: under it, a merge's after how it lands.
    var detail: String {
        guard case .merge(let merge) = self else { return what + "\n" + project }
        return "\(what)\n\(merge.method) · \(project)"
    }

    var button: String {
        switch self {
        case .merge: String(localized: "Merge")
        case .rerun: String(localized: "Run Again")
        case .stop: String(localized: "Stop")
        case .archive: String(localized: "Archive")
        }
    }
}
