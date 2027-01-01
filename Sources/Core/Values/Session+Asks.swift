import Foundation

/// A question an agent waits with, as its row has it: one line.
public enum AskLine {
    /// An agent's own question as its row shows it.
    public static func short(_ question: String) -> String {
        let line = first(question)
        return line.count > 126 ? String(line.prefix(125)) + "…" : line
    }

    /// Whether a permission's question shows everything it would allow. A question cut short, or a command of several
    /// lines, doesn't, so it is answered in the agent's own dialog, never with one click on a banner or the Dock.
    public static func isWhole(_ question: String) -> Bool { !question.hasSuffix("…?") }

    /// What Crush reports of every permission, which its dialog says better.
    public static let crushReport = "Permission required"

    /// The first line of it, without the spaces around.
    public static func first(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}

extension Session {
    /// The one question with answers to pick that it asks, by its words. nil for several, and for any other kind.
    public var oneQuestion: String? {
        guard let questions else { return choices == nil ? nil : summary }
        return questions.count == 1 ? questions[0].question : nil
    }

    /// `said`, its words in another language by what they were (`askWords`), and the question as its row has it.
    public func asks(in said: [String: String]) -> [String: String] {
        guard let told = questions?.first.flatMap({ said[$0.question] }) else { return said }
        return said.merging([summary: AskLine.short(told)]) { whole, _ in whole }
    }

    /// The digit beside each of `answers`, which picks it: its own menu's, so a key known by heart from the terminal
    /// means the same here. nil for one without.
    public func keys(of answers: [String]) -> [String?] {
        guard let own = choiceKeys, own.count == answers.count else { return answers.indices.map { "\($0 + 1)" } }
        return own.map { $0.isEmpty ? nil : $0 }
    }

    /// Whether the row has the words of what it waits for. An agent may say only that it asks.
    public var asksInWords: Bool { asksPermission || status == .waiting && (choices != nil || questions != nil) }

    /// Whether the session waits on a permission, such as "Claude needs your permission to use Bash" or a blocked OSC
    /// report of kind permission. Only a permission whose question shows all of it gets Allow / Deny where it's shown
    /// (`AskLine.isWhole`). A question of the agent's own is none, whatever it speaks of, nor is one that only its
    /// terminal takes an answer to: it has no `questionId`, and of Crush's the report says that its dialog wasn't read.
    public var asksPermission: Bool {
        if let own = questions?.first, AskLine.short(own.question) == summary { return false }
        let summary = summary.lowercased()
        return status == .waiting && questionId != "" && AskLine.isWhole(self.summary) && asksWhole == nil
            && self.summary != AskLine.crushReport
            && (["permission", "approve", "allow"].contains { summary.contains($0) } || PasswordAsk.asks(self.summary))
    }
}
