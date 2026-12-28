import Core
import Foundation

/// The lines of a chat's file that nobody said, which the agent's own terminal shows too.
extension ConversationTurns {
    private static let notice = HeldRegex(/(?s)<task-notification>(.*?)<\/task-notification>/)
    private static let summary = HeldRegex(/(?s)<summary>(.*?)<\/summary>/)
    private static let status = HeldRegex(/<status>([^<]+)<\/status>/)
    private static let call = HeldRegex(/<tool-use-id>([^<]+)<\/tool-use-id>/)
    private static let event = HeldRegex(/(?s)<event>(.*?)<\/event>/)
    private static let quoted = HeldRegex(/(?s)"(.*)"/)
    private static let fromKelp = HeldRegex(/(?s)^\s*<kelp from="([^"]*)"[^>]*>(.*?)<\/kelp>/)
    /// The most of a note's rest kept.
    private static let longest = 20_000

    /// The notes in an entry, each with the call it is about, if that is known.
    static func notes(_ entry: [String: Any]) -> [(note: ChatNotice, call: String?)] {
        guard entry["isSidechain"] as? Bool != true else { return [] }
        let attached = entry["attachment"] as? [String: Any]
        switch (entry["type"] as? String, attached?["type"] as? String ?? entry["subtype"] as? String) {
        case ("attachment", "goal_status"?): return goal(attached ?? [:]).map { [($0, nil)] } ?? []
        case ("attachment", "queued_command"?): return sent(attached?["prompt"], attached?["origin"])
        case ("system", "informational"?) where ["info", "suggestion"].contains(entry["level"] as? String): return []
        case ("system", "informational"?), ("system", "scheduled_task_fire"?):
            return said(entry["level"] as? String == "warning" ? .warned : .said, entry["content"])
        case ("system", "away_summary"?): return said(.recap, entry["content"])
        case ("event_msg", _):
            let event = entry["payload"] as? [String: Any]
            guard event?["type"] as? String == "task_complete" else { return [] }
            return failed(event?["error"]).map { [($0, nil)] } ?? []
        case ("user", _):
            let result = entry["toolUseResult"] as? [String: Any]
            if let answers = result?["answers"] as? [String: String] {
                return answered(result?["questions"] as? [[String: Any]] ?? [], answers)
            }
            return sent((entry["message"] as? [String: Any])?["content"], entry["origin"])
        case ("system", "compact_boundary"?):
            let sizes = entry["compactMetadata"] as? [String: Any]
            return [(compacted(sizes?["preTokens"], sizes?["postTokens"]), nil)]
        case ("system", "model_fallback"?), ("system", "model_refusal_fallback"?):
            guard let now = entry["fallbackModel"] as? String else { return [] }
            var note = ChatNotice(.model, now, from: entry["originalModel"] as? String)
            note.busy = (entry["trigger"] as? String)?.contains("overload") == true ? true : nil
            return [(note, nil)]
        case ("compaction", _):
            var note = compacted(entry["tokensBefore"], entry["tokensAfter"])
            note.more = rest(entry["summary"] as? String)
            return [(note, nil)]
        case ("model_change", _) where entry["resolvedModelIsFallback"] as? Bool == true:
            return (entry["model"] as? String).map { [(ChatNotice(.model, $0), nil)] } ?? []
        case ("custom_message", _): return jobs(entry)
        default: return []
        }
    }

    /// A line of the agent's terminal.
    private static func said(_ kind: ChatNotice.Kind, _ content: Any?) -> [(note: ChatNotice, call: String?)] {
        let all = (content as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let line = all.split(whereSeparator: \.isNewline).first.map(String.init) else { return [] }
        return [(ChatNotice(kind, line, more: rest(all, after: line)), nil)]
    }

    /// A request that failed, by what the agent wrote down of it.
    fileprivate static func failed(_ error: Any?) -> ChatNotice? {
        let words = (error as? [String: Any])?["message"] as? String ?? error as? String
        // The reason often stands below a status, so all of it goes in the line.
        let all = words.map { ProviderError.words($0).split(whereSeparator: \.isNewline).joined(separator: " ") }
        return WorkLog.firstLine(all).map { ChatNotice(.requestFailed, $0, more: rest(all, after: $0)) }
    }

    private static func answered(
        _ questions: [[String: Any]], _ answers: [String: String]
    ) -> [(note: ChatNotice, call: String?)] {
        questions.compactMap { asked in
            guard let question = asked["question"] as? String, let answer = answers[question] else { return nil }
            let offered = (asked["options"] as? [[String: Any]] ?? []).compactMap { option in
                (option["label"] as? String).map { label in
                    [label, option["description"] as? String].compactMap { $0 }.joined(separator: ": ")
                }
            }
            var note = ChatNotice(.answered, question, more: rest(offered.joined(separator: "\n")))
            note.answer = answer
            return (note, nil)
        }
    }

    private static func goal(_ status: [String: Any]) -> ChatNotice? {
        // The user set or cleared it, which says it is met.
        guard status["sentinel"] as? Bool != true else { return nil }
        guard status["met"] as? Bool == true else {
            return WorkLog.firstLine(status["reason"] as? String).map {
                ChatNotice(.goalChecked, $0, more: rest(status["reason"] as? String, after: $0))
            }
        }
        var note = ChatNotice(.goalMet)
        note.checks = status["iterations"] as? Int
        note.seconds = (status["durationMs"] as? NSNumber).map { $0.doubleValue / 1000 }
        return note
    }

    /// What came as a prompt though the user didn't write it. How an agent of the chat's own went is told in its row.
    private static func sent(_ content: Any?, _ origin: Any?) -> [(note: ChatNotice, call: String?)] {
        if let peer = origin as? [String: Any], peer["kind"] as? String == "peer" {
            guard peer["handback"] as? Bool != true, let body = peer["body"] as? String else { return [] }
            return message(body, from: peer["name"] as? String).map { [($0, nil)] } ?? []
        }
        let text = JSONL.texts(content).joined(separator: "\n")
        if let told = text.firstMatch(of: fromKelp.regex) {
            return message(String(told.2), from: String(told.1)).map { [($0, nil)] } ?? []
        }
        guard text.hasPrefix("<task-notification>") else { return [] }   // not one the user pasted into a message
        return text.matches(of: notice.regex).compactMap { found in
            guard let summary = found.1.firstMatch(of: summary.regex)?.1, !summary.hasPrefix("Agent \"") else {
                return nil
            }
            let event = found.1.firstMatch(of: event.regex).map { String($0.1) }
            let status = found.1.firstMatch(of: status.regex)?.1
            let kind: ChatNotice.Kind =
                switch status {
                case "completed": .finished
                case "failed": .failed
                default: .heard
                }
            // One that was stopped says by whom.
            let named = kind != .heard || status == nil
            let name = named ? summary.firstMatch(of: quoted.regex)?.1 ?? summary : summary
            return (
                ChatNotice(kind, WorkLog.firstLine(String(name)), more: rest(event)),
                found.1.firstMatch(of: call.regex).map { String($0.1) }
            )
        }
    }

    private static func message(_ body: String, from name: String?) -> ChatNotice? {
        WorkLog.firstLine(body).map { ChatNotice(.message, $0, from: name, more: rest(body, after: $0)) }
    }

    /// oh-my-pi's commands in the background, and the servers it looks after. Its agents have rows.
    private static func jobs(_ entry: [String: Any]) -> [(note: ChatNotice, call: String?)] {
        func all(_ key: String) -> [[String: Any]] {
            (entry["details"] as? [String: Any])?[key] as? [[String: Any]] ?? []
        }
        func ended(_ failed: Bool, _ name: Any?, _ command: Any?) -> (note: ChatNotice, call: String?) {
            let name = WorkLog.firstLine(name as? String ?? command as? String)
            return (ChatNotice(failed ? .failed : .finished, name, more: rest(command as? String, after: name)), nil)
        }
        switch entry["customType"] as? String {
        case "async-result":
            return all("jobs").filter { $0["type"] as? String == "bash" }
                .map { ended($0["status"] as? String == "failed", $0["intent"], $0["label"]) }
        case "launch-completion":
            return all("daemons").map {
                ended($0["state"] as? String == "failed", $0["label"] ?? $0["name"], $0["command"])
            }
        case "async-notify":
            return all("reports").map {
                let lines = ($0["lines"] as? [String] ?? []).joined(separator: "\n")
                return (ChatNotice(.heard, WorkLog.firstLine($0["id"] as? String), more: rest(lines)), nil)
            }
        default: return []
        }
    }

    private static func compacted(_ before: Any?, _ after: Any?) -> ChatNotice {
        var note = ChatNotice(.compacted)
        (note.before, note.after) = (before as? Int, after as? Int)
        return note
    }

    /// What a note unfolds to: nothing when `line` already says all of it.
    static func rest(_ text: String?, after line: String? = nil) -> String? {
        let all = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return all.isEmpty || all == line ? nil : String(all.prefix(longest))
    }
}

extension ConversationTurns.Reader {
    /// Adds an entry's notes, each a line of its own among the steps.
    mutating func note(_ entry: [String: Any]) {
        if entry["isCompactSummary"] as? Bool == true, let last = sources.indices.last,
            sources[last].note?.kind == .compacted
        {
            let content = (entry["message"] as? [String: Any])?["content"]
            sources[last].note?.more = ConversationTurns.rest(JSONL.texts(content).joined(separator: "\n\n"))
        }
        for (note, call) in ConversationTurns.notes(entry) { add(note, call: call) }
    }

    private mutating func add(_ note: ChatNotice, call: String? = nil) {
        endRun()
        turns.append(.init(role: .did, text: note.words))
        sources.append(Source(at: at, calls: call.map { [$0] } ?? [], note: note))
    }

    /// Notes the requests that failed for a message of pi's or oh-my-pi's. Those of one turn are one line.
    mutating func noteFailures(of message: [String: Any]) {
        let again = message["providerRetries"] as? [[String: Any]] ?? []   // sent again until one was taken
        let ended = message["stopReason"] as? String == "error"
        let last = [again.last?["status"], again.last?["reason"]].compactMap { $0.map { "\($0)" } }
        guard ended || !again.isEmpty,
            var failed = ConversationTurns.failed(ended ? message["errorMessage"] : last.joined(separator: " "))
        else { return }
        let asked = turns.lastIndex { $0.role == .user } ?? 0
        let before = sources.indices.last { $0 >= asked && sources[$0].note?.kind == .requestFailed }
        failed.times = again.count + (ended ? 1 : 0) + (before.flatMap { sources[$0].note?.times } ?? 0)
        guard let before else { return add(failed) }
        sources[before].note = failed
        turns[before].text = failed.words
    }
}
