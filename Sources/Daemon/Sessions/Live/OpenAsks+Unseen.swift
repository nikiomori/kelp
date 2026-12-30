import Agents
import Core
import Foundation

// What is asked where only the agent's terminal can take the answer: a question whose menu isn't on the screen, of an
// agent that is answered in its menu (Codex, Qwen Code), and several at once on a host, whose reports don't say which
// of them is on its screen. No button of Kelp's would answer these, so the row says who asks what, and its card has
// the terminal alone.

extension LiveSession.State {
    /// The question that waits for a menu the screen doesn't show: the chat's own, or else that of an agent it started.
    /// Codex keeps such an agent's behind /subagents while its own prompt is in use.
    var unseen: OpenAsk? {
        guard menuFollows, dialog.menu == nil else { return nil }
        return kept.open.first { $0.by.isEmpty } ?? kept.open.first
    }

    /// Whether the row asks only what agents it started ask, off the screen, and its own turn is over. Its prompt takes
    /// text as ever then, and no key of its own ends what they ask.
    var onlyHelpersAsk: Bool {
        guard record.status == .waiting, let turn = kept.ownTurn, turn != .runs else { return false }
        return unseen?.by.isEmpty == false
    }

    /// Says on the row who asks what, once that is told without a menu. Returns whether it is news.
    mutating func saysUnseen() -> Bool {
        guard record.status == .waiting, kelpQuestion == nil, let unseen, let told = unseen.told else { return false }
        let task = record.subagentTasks?[unseen.by], kind = record.subagents?[unseen.by]
        let words = whoAsks([told.question], by: [task, kind].compactMap(\.self).first { !$0.isEmpty })
        guard record.summary != words else { return false }
        (record.summary, askedWords) = (words, words)
        (record.asksWhole, record.asksNote) = (nil, nil)
        menuID = UUID()
        return true
    }

    /// "Make tests asks: touch a.txt". The chat's own agent asks unless `who` does.
    /// Limit: a command with "allow", "approve" or "permission" in it reads as a permission (`Session.asksPermission`).
    /// Its buttons only open the terminal.
    func whoAsks(_ questions: [String], by who: String? = nil) -> String {
        let what = questions.map { $0.hasPrefix("Allow ") ? String($0.dropFirst(6).dropLast()) : $0 }
        return String(localized: "\(who ?? agent.name) asks: \(what.joined(separator: ", "))")
    }

    /// Another question than the one on the row is told as a new one, once its menu is read or there is none
    /// (`defers`).
    mutating func tellsAnother() {
        if record.status == .waiting { (record.status, record.summary, rowSays) = (.working, "", "") }
    }

    /// A notice says that a dialog of `helper`, an agent it started, is on its screen: what its hook told is asked.
    mutating func dialogCame(for helper: String?) {
        guard let index = noticesDue.lastIndex(where: { $0.by == helper }) else { return }
        let ask = noticesDue.remove(at: index)
        kept.open.append(ask)
        ask.told.map { tells($0) }
    }
}
