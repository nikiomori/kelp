import Foundation

/// The first message of a chat on a task (`TaskTree`): the task and the user's own words, and then, in a tag of its
/// own, how Kelp wants it done. The agent reads all of it, and the chat folds the tag.
public struct TaskBrief: Sendable, Equatable {
    public var title, words, wrote: String
    /// What the part for the agent alone begins with.
    public static let opens = "<kelp-told>"
    private static let closes = "</kelp-told>", wrote = "\n\nThe user wrote: “"

    public init(title: String, words: String, wrote: String) {
        self.title = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        (self.words, self.wrote) = (words, wrote)
    }

    /// Reads what stands before `opens`. nil when that is no task's.
    public init?(_ text: String) {
        guard let title = text.range(of: "\n\n"),
            let wrote = text.range(of: Self.wrote, range: title.lowerBound..<text.endIndex)
        else { return nil }
        self.title = String(text[..<title.lowerBound])
        words = String(text[title.lowerBound..<wrote.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let said = text[wrote.upperBound...]
        self.wrote = String(said.last == "”" ? said.dropLast() : said)
    }

    /// The whole message, with what the agent alone is `told`.
    public func message(telling told: String) -> String {
        "\(title)\n\n\(words)\(Self.wrote)\(wrote)”\n\n\(Self.opens)\n\(told)\n\(Self.closes)"
    }

    /// What of `part`, a message from `opens` on, Kelp told the agent. A long message is cut before the tag closes.
    public static func told(_ part: String) -> String {
        part.replacingOccurrences(of: opens, with: "").replacingOccurrences(of: closes, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `message` as a list or another program shows it: a task's without the part for its agent, and any other as is.
    public static func shown(_ message: String) -> String {
        guard let told = message.range(of: "\n\n" + opens), let brief = TaskBrief(String(message[..<told.lowerBound]))
        else { return message }
        return "\(brief.title)\n\n\(brief.words)\n\n“\(brief.wrote)”"
    }
}
