import Foundation

/// The plan an agent keeps while it works, from its own list: Claude Code's TodoWrite or Codex's update_plan, which
/// send the whole list with every change. Nothing of it is read from the screen.
public struct SessionPlan: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable, CaseIterable {
        case done, now, todo
    }
    public struct Item: Codable, Sendable, Equatable {
        /// The step in the plan's words: the one under way as the agent says it is doing it ("Running tests").
        public var text: String
        public var state: State
        public init(_ text: String, _ state: State) {
            self.text = text
            self.state = state
        }
    }

    public var items: [Item]
    public init(_ items: [Item]) { self.items = items }

    public var done: Int { items.count { $0.state == .done } }
    /// Every step is done, so the plan goes when the turn ends.
    public var finished: Bool { done == items.count }
    /// The step the agent is on.
    public var now: Item? { items.first { $0.state == .now } }

    /// Reads the plan from a PreToolUse hook's payload. nil for any other tool or event; an empty plan when the agent
    /// cleared its list.
    public init?(hook payload: JSONValue) {
        guard payload["hook_event_name"]?.string == "PreToolUse" else { return nil }
        let input = payload["tool_input"]
        let (list, words): ([JSONValue]?, (JSONValue, State) -> String?) =
            switch payload["tool_name"]?.string {
            case "TodoWrite":
                (
                    input?["todos"]?.array,
                    { item, state in (state == .now ? item["activeForm"]?.string : nil) ?? item["content"]?.string }
                )
            case "update_plan": (input?["plan"]?.array, { item, _ in item["step"]?.string })
            default: (nil, { _, _ in nil })
            }
        guard let list else { return nil }
        items = list.compactMap { item in
            let state: State =
                switch item["status"]?.string {
                case "completed": .done
                case "in_progress": .now
                default: .todo
                }
            let text = words(item, state)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : Item(text, state)
        }
    }
}
