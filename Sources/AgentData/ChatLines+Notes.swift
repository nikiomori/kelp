import Core
import Foundation

extension ChatLines {
    /// What the user typed to set a goal, or to take it up again ("resume"). The agent has it in words for its model.
    static func goal(typed words: String, at: Date) -> [String: Any] {
        message(["role": "user", "content": [text("/goal " + words)]], at: at)
    }

    /// The goal as it is now, in the words and with the state its agent has. nil words: it has none. `seconds` is how
    /// long it worked toward it until `at`, which not every agent keeps.
    static func goal(
        _ words: Any?, _ state: Any?, seconds: Double? = nil, tokens: Any? = nil, at: Date? = nil
    ) -> [String: Any] {
        let goal: [String: Any?] = [
            "objective": words, "status": state, "timeUsedSeconds": seconds, "tokensUsed": tokens
        ]
        return [
            "type": "mode_change", "mode": state as? String == "active" ? "goal" : "goal_paused",
            "timestamp": at.map(stamp) ?? "", "data": ["goal": goal.compactMapValues { $0 }]
        ]
    }

    /// The agent goes on from `summary`, which some put between tags, and no longer from all that was said before. How
    /// much it was and is, in tokens.
    static func compacted(_ summary: Any?, from before: Any? = nil, to after: Any? = nil, at: Date) -> [String: Any] {
        let words = summary as? String ?? "", inside = words.wholeMatch(of: tagged.regex).map { String($0.2) }
        return ["type": "compaction", "timestamp": stamp(at), "summary": headed(inside ?? words)]
            .merging(["tokensBefore": before, "tokensAfter": after].compactMapValues { $0 }) { $1 }
    }
    private static let tagged = HeldRegex(/(?s)\s*<(\w+)>(.*)<\/\1>\s*/)

    /// Copilot and Qwen Code put each part of a summary between tags. Their names are its headings: "Work done".
    private static func headed(_ summary: String) -> String {
        summary.replacing(closing.regex, with: "")
            .replacing(opening.regex) {
                $0.1.prefix(1).uppercased() + $0.1.dropFirst().replacing("_", with: " ") + "\n"
            }
            .replacing(/\n{3,}/, with: "\n\n")
    }
    private static let opening = HeldRegex(/(?m)^[ \t]*<(\w+_\w+|overview|history)>[ \t]*\n?/)
    private static let closing = HeldRegex(/(?m)[ \t]*<\/(?:\w+_\w+|overview|history)>[ \t]*$/)
}
