import Core
import Foundation

/// What Grok's updates say of the agents it started, its list and its goal, as pi's lines.
struct GrokWork {
    /// The calls that started an agent, what each is for, and the agent's id once it is told.
    private var calls: [(id: String, task: String?, agent: String?)] = []
    private var goal: String?   // the id of the one that was last told of
    private static let named = HeldRegex(/subagent_id: ([0-9a-f-]{36})/)

    mutating func called(_ id: String, _ name: String, _ sent: [String: Any]) {
        if name == "spawn_subagent" { calls.append((id, sent["description"] as? String, nil)) }
    }

    /// The agent of the call that `said` came of. One that goes on by itself is only named there. nil for a call that
    /// started none, which waits for one no more.
    mutating func helper(of call: String, _ said: [[String: Any]]) -> ChatLines.Helper? {
        guard let index = calls.firstIndex(where: { $0.id == call }) else { return nil }
        let words = said.lazy.compactMap { $0["text"] as? String }
        calls[index].agent =
            calls[index].agent ?? words.compactMap { $0.firstMatch(of: Self.named.regex) }.first.map { String($0.1) }
        guard let agent = calls[index].agent else {
            calls.remove(at: index)
            return nil
        }
        return .init(id: agent)
    }

    mutating func read(_ update: [String: Any], at: Date) -> [[String: Any]] {
        let agent = update["subagent_id"] as? String
        switch update["sessionUpdate"] as? String {
        case "subagent_spawned":
            // It says what the agent is for, not which call started it. A goal and a workflow start some without one.
            guard let agent, !calls.contains(where: { $0.agent == agent }),
                let index = calls.firstIndex(where: {
                    $0.agent == nil && $0.task == update["description"] as? String
                })
            else { return [] }
            calls[index].agent = agent
            return [ChatLines.started(.init(id: agent), by: calls[index].id, at: at)]
        case "subagent_finished":
            guard let agent else { return [] }
            let report = update["output"] as? String ?? (update["error"] as? String).map(Self.reason)
            let isDone = update["status"] as? String == "completed"
            return [ChatLines.ended(.init(id: agent, done: isDone, report: report), at: at)]
        case "plan":
            // A step it gave up is "completed" here.
            let steps = (update["entries"] as? [[String: Any]])?.filter {
                ($0["_meta"] as? [String: Any])?["cancelled"] as? Bool != true
            }
            return [ChatLines.plan(steps, at: at)]
        case "goal_updated": return goal(update, at: at)
        default: return []
        }
    }

    /// Why a request of an agent's failed: what the server said stands as JSON among Grok's own words, and what Grok
    /// runs on under it.
    private static func reason(_ error: String) -> String {
        let said = error.firstIndex(of: "{").flatMap { JSONL.object(Data(error[$0...].utf8))?["message"] as? String }
        return said?.components(separatedBy: "\n\n").first ?? error
    }

    /// The goal as it is now. What the user typed to give it stands in no message, so its first word brings that too.
    private mutating func goal(_ update: [String: Any], at: Date) -> [[String: Any]] {
        let status = update["status"] as? String ?? "", id = update["goal_id"] as? String
        let stands = ["active", "blocked", "budget_limited", "interrupted"].contains(status)
        let worked = (update["elapsed_ms"] as? NSNumber)?.doubleValue ?? 0
        let now = ChatLines.goal(
            stands || status.hasSuffix("paused") ? update["objective"] : nil, status, seconds: worked / 1000,
            tokens: update["tokens_used"], at: at)
        defer { goal = id }
        guard id != goal, update["last_event"] as? String == "goal_created", let words = update["objective"] as? String
        else { return [now] }
        return [ChatLines.goal(typed: words, at: at), now]
    }
}
