import Core
import Foundation

/// The agents a call starts: what each was asked, and when it is done, as the file tells. Most go on in the background,
/// so the call's own result comes at once and says only their ids; a notice comes later.
extension WorkLog {
    typealias Helper = SessionConversation.Helper
    private static let notices = HeldRegex(/(?s)<task-notification>(.*?)<\/task-notification>/)
    private static let taskId = HeldRegex(/<task-id>([^<]+)<\/task-id>/)
    private static let status = HeldRegex(/<status>([^<]+)<\/status>/)
    private static let result = HeldRegex(/(?s)<result>(.*)<\/result>/)
    private static let taskResult = HeldRegex(/(?s)<task-result id="([^"]+)"[^>]*>(.*?)<\/task-result>/)
    private static let output = HeldRegex(/(?s)<(?:output|preview)>(.*?)<\/(?:output|preview)>/)

    /// Its first line that isn't empty or a heading, short enough for a row.
    static func firstLine(_ text: String?) -> String? {
        let lines = (text ?? "").split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (lines.first { !$0.hasPrefix("#") } ?? lines.first).map { String($0.prefix(300)) }
    }

    /// Notes how an agent went. The first word of its end stays.
    mutating func ended(_ id: String, at: Date, failed: Bool, report: String?) {
        guard let call = starters[id] else { return }
        change(call) { call in
            guard let index = call.helpers.firstIndex(where: { $0.id == id }) else { return }
            if call.helpers[index].ended == nil {
                call.helpers[index].ended = at
                call.helpers[index].failed = failed ? true : nil
            }
            call.helpers[index].report = Self.firstLine(report) ?? call.helpers[index].report
        }
    }

    /// Notes which call the agent `id` works for. One given more to do goes on for the new one.
    mutating func works(_ id: String, for call: String, at: Date) {
        if let before = starters[id], before != call { ended(id, at: at, failed: false, report: nil) }
        starters[id] = call
    }

    // MARK: Claude Code

    static func helper(_ input: [String: Any], of call: Call) -> Helper {
        Helper(
            id: call.id, task: firstLine(input["description"] as? String ?? input["prompt"] as? String) ?? "",
            kind: input["subagent_type"] as? String, started: call.at)
    }

    /// The result of the call that started an agent: its report, or only its id while it works in the background.
    mutating func claudeHelper(of index: Int, _ detail: [String: Any]?, at: Date) {
        let call = calls[index], id = detail?["agentId"] as? String ?? call.id
        starters[id] = call.id
        change(call.id) { $0.helpers[0].id = id }
        if detail?["status"] as? String == "async_launched", !call.failed { return }
        let words = (detail?["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.first
        ended(id, at: at, failed: call.failed, report: detail?["handback"] as? String ?? words)
    }

    /// The notices in a message that background work ended.
    mutating func claudeNotice(_ content: Any?, at: Date) {
        let text =
            content as? String
            ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
        guard !starters.isEmpty, text.contains("<task-notification>") else { return }
        for notice in text.matches(of: Self.notices.regex) {
            guard let id = notice.1.firstMatch(of: Self.taskId.regex)?.1 else { continue }
            let status = notice.1.firstMatch(of: Self.status.regex)?.1
            ended(
                String(id), at: at, failed: status != "completed",
                report: notice.1.firstMatch(of: Self.result.regex).map { String($0.1) })
        }
    }

    // MARK: oh-my-pi, and the agents whose lines become pi's (`ChatLines`)

    static func piHelpers(_ args: [String: Any], of call: Call) -> [Helper] {
        let tasks = args["tasks"] as? [[String: Any]] ?? [args]
        return tasks.enumerated().map { index, task in
            func word(_ keys: String..., in args: [String: Any]) -> String? {
                keys.lazy.compactMap { firstLine(args[$0] as? String) }.first
            }
            let kind = ["agent", "subagent_type", "agent_type"]
            return Helper(
                id: "\(call.id) \(index)", task: word("task", "title", "prompt", "name", in: task) ?? "",
                kind: kind.lazy.compactMap { (task[$0] ?? args[$0]) as? String }.first, started: call.at)
        }
    }

    /// The agents a call started, or those a `wait` waited for.
    mutating func piHelpers(_ message: [String: Any], of id: String, at: Date) {
        let details = message["details"] as? [String: Any]
        if call(id)?.helpers.isEmpty == false {
            let failed = message["isError"] as? Bool == true
            piProgress(
                details, of: id, at: at, over: failed || details?["async"] == nil, failed: failed,
                report: JSONL.texts(message["content"]).first)
        }
        for job in details?["jobs"] as? [[String: Any]] ?? [] where message["toolName"] as? String == "wait" {
            guard let id = job["id"] as? String, let status = job["status"] as? String, status != "running" else {
                continue
            }
            let settled = (job["settledAtMs"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            ended(
                id, at: settled ?? at, failed: status != "completed",
                report: job["resultText"] as? String ?? job["errorText"] as? String)
        }
    }

    /// A `job_result` has the call's result once all of its agents are done, and an `async-result` each agent's words.
    mutating func piNotice(_ entry: [String: Any], at: Date) {
        if entry["customType"] as? String == "job_result", let data = entry["data"] as? [String: Any],
            data["toolName"] as? String == "task", let id = data["toolCallId"] as? String
        {
            piProgress((data["result"] as? [String: Any])?["details"] as? [String: Any], of: id, at: at, over: true)
        }
        guard entry["customType"] as? String == "async-result", !starters.isEmpty else { return }
        let content = entry["content"], jobs = (entry["details"] as? [String: Any])?["jobs"] as? [[String: Any]] ?? []
        let text =
            content as? String
            ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
        let reports = Dictionary(
            text.matches(of: Self.taskResult.regex).map { result in
                (String(result.1), result.2.firstMatch(of: Self.output.regex).map { String($0.1) })
            }, uniquingKeysWith: { first, _ in first })
        for job in jobs {
            guard let id = job["agentId"] as? String ?? job["jobId"] as? String else { continue }
            ended(
                id, at: at, failed: job["status"] as? String != "completed",
                report: (reports[id] ?? nil) ?? job["resultText"] as? String)
        }
    }

    /// Takes the agents' ids, in the order they were asked for, and how they went once they are `over`. A result that
    /// names none has the words of the one its call waited for, `report`.
    private mutating func piProgress(
        _ details: [String: Any]?, of call: String, at: Date, over: Bool, failed: Bool = false, report: String? = nil
    ) {
        let all = details?["progress"] as? [[String: Any]] ?? []
        for (index, one) in all.enumerated() {
            guard let id = one["id"] as? String else { continue }
            works(id, for: call, at: at)
            change(call) { call in
                guard call.helpers.indices.contains(index) else { return }
                call.helpers[index].id = id
                call.helpers[index].kind = one["agent"] as? String ?? call.helpers[index].kind
            }
            let status = one["status"] as? String
            if over, status != "running" {
                ended(id, at: at, failed: failed || status != "completed", report: one["report"] as? String)
            }
        }
        if over, all.isEmpty {
            change(call) {
                for index in $0.helpers.indices {
                    $0.helpers[index].ended = at
                    $0.helpers[index].failed = failed ? true : nil
                    $0.helpers[index].report = Self.firstLine(report)
                }
            }
        }
    }
}
