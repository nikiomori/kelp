import Foundation

/// What an agent says as it asks: its question, the answers it offers and what it says of them. What Kelp says itself
/// is none of it ("Allow editing App.swift?"), nor is the command or the edit it asks about.
public struct AskWords: Codable, Hashable, Sendable {
    /// The question and what the agent says of it and of its answers, and the answers without their mark (`split`).
    public let says: [String], answers: [String]
    /// The command it asks about, which an answer may name: "don't ask again for: touch *".
    public let command: String?

    public init(says: [String], answers: [String] = [], command: String? = nil) {
        self.says = says.filter { !$0.isEmpty }
        self.answers = answers.map { Self.split($0).words }
        self.command = command
    }

    public init(_ asked: SessionQuestion) {
        self.init(says: [asked.question] + asked.options.map(\.about), answers: asked.options.map(\.label))
    }

    public var all: [String] { says + answers }

    /// `answer` without the mark of the one the agent would pick, "Redis (Recommended)", and whether it had it.
    public static func split(_ answer: String) -> (words: String, recommended: Bool) {
        guard let mark = answer.range(of: #"\s*\(recommended\)\s*$"#, options: [.regularExpression, .caseInsensitive])
        else { return (answer, false) }
        return (String(answer[..<mark.lowerBound]), true)
    }

    /// `answer` as `said` has it, which holds what the agent says in the reader's language by what it was. The user's
    /// own words may stand in an answer's place, and stay.
    public static func told(
        _ answer: String, _ said: [String: String], recommended mark: String = "Recommended"
    ) -> String {
        func one(_ answer: String) -> String? {
            let (words, recommended) = split(answer)
            return said[words].map { recommended ? "\($0) (\(mark))" : $0 }
        }
        let parts = answer.components(separatedBy: ", ").map(one)   // several may be picked
        return one(answer) ?? (parts.contains(nil) ? answer : parts.compactMap(\.self).joined(separator: ", "))
    }
}

extension Session {
    /// What it asks, a part for each that is in one language: every question of its own, or its program's dialog and
    /// what the agent says beside it.
    public var askWords: [AskWords] {
        guard status == .waiting else { return [] }
        if let questions { return questions.map(AskWords.init) }
        let answers = choices ?? [], note = asksNote.map { [$0] } ?? []
        // One of its own may begin like a permission. It says what its answers mean.
        if let choiceNotes { return [AskWords(says: [summary] + choiceNotes + note, answers: answers)] }
        let isKelps = summary.hasPrefix("Allow ")
        let command = asksWhole ?? (isKelps ? String(summary.dropFirst(6).dropLast()) : nil)
        return [AskWords(says: isKelps ? [] : [summary], answers: answers, command: command), AskWords(says: note)]
            .filter { !$0.all.isEmpty }
    }
}

/// An answered question, by what was offered then.
/// Limit: where only what was picked is known (Codex asking from a script), that stays as it is.
extension ChatNotice {
    private var offered: [(answer: String, about: String)] {
        (more ?? "").split(separator: "\n").map {
            let parts = $0.split(separator: ": ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            return (parts[0], parts.count > 1 ? parts[1] : "")
        }
    }
    /// The question, as its card asked it. nil for any other note.
    public var askWords: AskWords? {
        guard kind == .answered, let text else { return nil }
        return AskWords(says: [text] + offered.map(\.about), answers: offered.map(\.answer))
    }
    /// The note in the words of `said` (`AskWords.told`).
    public func told(_ said: [String: String], recommended mark: String = "Recommended") -> ChatNotice {
        guard !said.isEmpty else { return self }
        func answer(_ words: String) -> String { AskWords.told(words, said, recommended: mark) }
        var told = self
        told.text = text.map { said[$0] ?? $0 }
        told.answer = self.answer.map(answer)
        told.more = more.map { _ in
            offered.map { answer($0.answer) + ($0.about.isEmpty ? "" : ": \(said[$0.about] ?? $0.about)") }
                .joined(separator: "\n")
        }
        return told
    }
}
