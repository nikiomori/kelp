import Core
import Foundation

/// Reads a chat's goal and plan from the lines of its file, oldest first: the last that says so counts.
/// Limit: a step of Claude Code's task list made before what is read is known only once a reminder lists it again.
struct ChatAimsReader: Sendable {
    private struct Task { var id: String, item: SessionPlan.Item, active: String? }
    /// Claude Code's task list, which it changes a task at a time.
    private var tasks: [Task] = []
    /// The tasks whose ids aren't told yet, by the call that makes each.
    private var making: [String: Task] = [:]
    private var goal: ChatAims.Goal?, plan: [ChatAims.Phase] = []

    private var all: [ChatAims.Phase] {
        (tasks.isEmpty ? plan : [.init(items: tasks.map(Self.shown))]).filter { !$0.items.isEmpty }
    }
    /// The plan once every step of it is done.
    var finished: [ChatAims.Phase]? {
        let all = all
        return all.isEmpty || all.contains { $0.done < $0.items.count } ? nil : all
    }

    /// nil for a chat with neither. A plan whose every step is done is none.
    var aims: ChatAims? {
        let open = finished == nil ? all : []
        return open.isEmpty && goal == nil ? nil : ChatAims(plan: open, goal: goal)
    }

    mutating func read(_ entry: [String: Any]) {
        guard entry["isSidechain"] as? Bool != true else { return }
        let message = entry["message"] as? [String: Any], at = JSONL.date(entry["timestamp"])
        switch entry["type"] as? String {
        case "assistant":
            for call in message?["content"] as? [[String: Any]] ?? [] where call["type"] as? String == "tool_use" {
                claude(call["name"] as? String, call["input"] as? [String: Any] ?? [:], id: call["id"] as? String)
            }
        case "user":
            guard !making.isEmpty, let results = message?["content"] as? [[String: Any]] else { return }
            for result in results {
                guard let made = (result["tool_use_id"] as? String).flatMap({ making.removeValue(forKey: $0) }),
                    let task = (entry["toolUseResult"] as? [String: Any])?["task"] as? [String: Any],
                    let id = task["id"] as? String
                else { continue }
                // A new list starts when the one before it is over.
                if tasks.allSatisfy({ $0.item.state == .done }) { tasks = [] }
                tasks.append(Task(id: id, item: made.item, active: made.active))
            }
        case "attachment": if let attached = entry["attachment"] as? [String: Any] { claude(attached, at: at) }
        case "response_item":
            let payload = entry["payload"] as? [String: Any]
            guard payload?["name"] as? String == "update_plan", let sent = payload?["arguments"] as? String,
                let steps = JSONL.object(Data(sent.utf8))?["plan"] as? [[String: Any]]
            else { return }
            plan = [.init(items: steps.compactMap { Self.item($0["step"], $0["status"]) })]
        case "message" where message?["toolName"] as? String == "todo" && message?["isError"] as? Bool != true:
            phases(message?["details"])
        case "message" where message?["role"] as? String == "assistant":
            // Those whose files are rewritten as pi's send the whole list each time.
            for call in message?["content"] as? [[String: Any]] ?? [] where call["name"] as? String == "todo" {
                let sent = call["arguments"] as? [String: Any]
                if let list = sent?["todos"] as? [[String: Any]], sent?["merge"] as? Bool != true {
                    phases(["phases": [["tasks": list]]])
                }
            }
        case "custom" where entry["customType"] as? String == "user_todo_edit": phases(entry["data"])
        case "mode_change": mode(entry, at: at)
        default: break
        }
    }

    // MARK: Claude Code

    private static func shown(_ task: Task) -> SessionPlan.Item {
        SessionPlan.Item(task.item.state == .now ? task.active ?? task.item.text : task.item.text, task.item.state)
    }

    private mutating func claude(_ tool: String?, _ input: [String: Any], id: String?) {
        switch tool {
        case "TodoWrite":
            let todos = input["todos"] as? [[String: Any]] ?? []
            plan = [
                .init(
                    items: todos.compactMap { todo in
                        let now = todo["status"] as? String == "in_progress"
                        return Self.item((now ? todo["activeForm"] : nil) ?? todo["content"], todo["status"])
                    })
            ]
        case "TaskCreate":
            guard let id, let item = Self.item(input["subject"], nil) else { return }
            making[id] = Task(id: "", item: item, active: input["activeForm"] as? String)
        case "TaskUpdate":
            guard let index = tasks.firstIndex(where: { $0.id == input["taskId"] as? String }) else { return }
            if input["status"] as? String == "deleted" {
                tasks.remove(at: index)
                return
            }
            if let subject = input["subject"] as? String { tasks[index].item.text = subject }
            if let active = input["activeForm"] as? String { tasks[index].active = active }
            if let status = input["status"] as? String { tasks[index].item.state = Self.state(status) }
        default: break
        }
    }

    private mutating func claude(_ attached: [String: Any], at: Date?) {
        switch attached["type"] as? String {
        case "goal_status":
            // It is said again after each turn that didn't reach it.
            guard attached["met"] as? Bool != true, let text = attached["condition"] as? String else {
                goal = nil
                return
            }
            if goal?.text != text { goal = .init(text, since: at) }
        case "task_reminder":   // the whole list
            guard let all = attached["content"] as? [[String: Any]], !all.isEmpty else { return }
            tasks = all.compactMap { task in
                guard let id = task["id"] as? String, let item = Self.item(task["subject"], task["status"]) else {
                    return nil
                }
                return Task(id: id, item: item, active: task["activeForm"] as? String)
            }
        default: break
        }
    }

    // MARK: oh-my-pi

    private mutating func phases(_ list: Any?) {
        guard let all = (list as? [String: Any])?["phases"] as? [[String: Any]] else { return }
        plan = all.map { phase in
            let tasks = phase["tasks"] as? [[String: Any]] ?? []
            return .init(
                name: phase["name"] as? String,
                items: tasks.filter { !["abandoned", "cancelled"].contains($0["status"] as? String) }
                    .compactMap { Self.item($0["content"], $0["status"]) })
        }
    }

    /// A goal is one of oh-my-pi's modes, which end one another. It counts the time worked, up to when it said so.
    private mutating func mode(_ entry: [String: Any], at: Date?) {
        let mode = entry["mode"] as? String ?? ""
        guard ["goal", "goal_paused"].contains(mode),
            let set = (entry["data"] as? [String: Any])?["goal"] as? [String: Any],
            let text = set["objective"] as? String, set["status"] as? String != "complete"
        else {
            goal = nil
            return
        }
        let worked = (set["timeUsedSeconds"] as? NSNumber)?.doubleValue
        let paused = mode == "goal_paused" || set["status"] as? String == "paused"
        goal = .init(
            text, since: paused ? nil : at?.addingTimeInterval(-(worked ?? 0)), paused: paused ? worked : nil,
            tokens: (set["tokensUsed"] as? Int).flatMap { $0 > 0 ? $0 : nil })
    }

    private static func state(_ status: String?) -> SessionPlan.State {
        switch status {
        case "completed": .done
        case "in_progress": .now
        default: .todo
        }
    }
    private static func item(_ text: Any?, _ status: Any?) -> SessionPlan.Item? {
        let text = (text as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : .init(text, state(status as? String))
    }
}
