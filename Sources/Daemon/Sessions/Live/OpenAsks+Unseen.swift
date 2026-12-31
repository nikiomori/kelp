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

    /// Whether the row asks what only the terminal can answer.
    var asksElsewhere: Bool {
        kelpQuestion == nil && (unseen != nil || kept.hostAsks.count > 1 && dialog.menu == nil)
    }

    /// Says on the row who asks what, once that is told without a menu. Returns whether it is news.
    mutating func saysUnseen() -> Bool {
        guard record.status == .waiting, kelpQuestion == nil, let unseen, let told = unseen.told else { return false }
        let task = record.subagentTasks?[unseen.by], kind = record.subagents?[unseen.by]
        let words = whoAsks([told.question], by: [task, kind].compactMap(\.self).first { !$0.isEmpty })
        guard let words, record.summary != words else { return false }
        (record.summary, askedWords) = (words, words)
        (record.asksWhole, record.asksNote) = (nil, nil)
        return true
    }

    /// What the agent on a host may have open after `report`, which asked `question`: an answer is typed there without
    /// a look at the screen, so only a question that is certainly alone gets one. One said again to a new connection
    /// may have others before it, a permission in no words says nothing to allow, and the end of any tool of Codex's
    /// may leave a question open: a "" stands for what isn't known, until the turn is over or the next begins.
    /// Limit: a single question has no Allow after a dropped connection either.
    func hostAsks(_ open: [String], after report: ProgramStatus.Report, asking question: String?) -> [String] {
        guard report.state == "blocked" else {
            let isTools = report.state == "working" && report.conv == nil && record.agent == Session.codexAgent
            return isTools && record.tmux != nil && (report.again || !open.isEmpty) ? [""] : []
        }
        guard let question else {
            return report.kind == "permission" && report.msg == nil && record.tmux != nil ? ["", ""] : []
        }
        if report.again { return ["", question] }
        // Two hooks tell a question of the agent's own.
        let isForm = report.hook?["tool_name"]?.string == "AskUserQuestion"
        return open.filter { !isForm || $0 != question } + [question]
    }

    /// "Make tests asks: touch a.txt". The chat's own agent asks unless `who` does.
    func whoAsks(_ questions: [String], by who: String? = nil) -> String? {
        guard !questions.isEmpty else { return nil }
        let said = questions.enumerated().filter { questions.firstIndex(of: $1) == $0 }.map(\.element)
        let what = said.map { $0.hasPrefix("Allow ") ? String($0.dropFirst(6).dropLast()) : $0 }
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
