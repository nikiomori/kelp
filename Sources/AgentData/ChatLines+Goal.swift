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
}
