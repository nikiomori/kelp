import Core
import Foundation

extension Hooks {
    /// Returns what a hook's notification puts on the row. Claude Code's PermissionRequest (which `kelp hook` passes on
    /// as "permission_request" with its tool) comes as the dialog opens and says what the tool would run. The generic
    /// "Claude needs your permission to use Bash" Notification that Claude Code sends six seconds later doesn't replace
    /// that.
    public static func message(_ notification: JSONValue, alreadyWaiting: Bool) -> String? {
        switch notification["notification_type"]?.string {
        case "permission_request": permissionAsk(notification)
        case "permission_prompt" where alreadyWaiting: nil
        default: notification["message"]?.string
        }
    }

    /// Returns the permission as a question naming the tool and what it would act on, such as "Allow rm -rf
    /// node_modules?" or "Allow editing Sources/App.swift?". AskUserQuestion goes through the same dialog, and for it
    /// this returns its first question, not a permission.
    public static func permissionAsk(_ notification: JSONValue) -> String {
        let tool = notification["tool_name"]?.string ?? "", input = notification["tool_input"] ?? .null
        if tool == "AskUserQuestion", let question = input["questions"]?.array?.first?["question"]?.string.map(asked),
            !question.isEmpty
        {
            return question
        }
        if tool == PlanAsk.tool { return PlanAsk.question }
        func field(_ key: String) -> String? { input[key]?.string.map(oneLine).flatMap { $0.isEmpty ? nil : $0 } }
        // A path reads relative to the session's folder when inside it, or from "~" when elsewhere in the home folder.
        func short(_ path: String) -> String {
            notification["cwd"]?.string.flatMap { Paths.relative(path, to: $0) }
                ?? (path as NSString).abbreviatingWithTildeInPath
        }
        func file(_ key: String) -> String? { field(key).map(short) }
        // A command with more lines than are shown ends in "…", because what's asked isn't all on screen
        // (`Hooks.shownWhole`).
        func whole(_ key: String) -> String? {
            let lines = input[key]?.string?.split(whereSeparator: \.isNewline) ?? []
            return field(key).map { lines.count { !$0.allSatisfy(\.isWhitespace) } > 1 ? $0 + " …" : $0 }
        }
        let name = tool.hasPrefix("mcp__") ? tool.dropFirst(5).replacingOccurrences(of: "__", with: ": ") : tool
        let what: String? =
            switch tool {
            case "Bash": whole("command")
            case "Edit", "MultiEdit", "NotebookEdit":
                file("file_path").map { "editing " + $0 } ?? file("notebook_path").map { "editing " + $0 }
            case "Write": file("file_path").map { "writing " + $0 }
            case "Read": file("file_path").map { "reading " + $0 }
            case "apply_patch": patching(input["command"]?.string ?? "", short)
            case "WebFetch": field("url").map { "fetching " + (URL(string: $0)?.host ?? $0) }
            case "WebSearch": field("query").map { "searching the web for “\($0)”" }
            default: whole("details").map { "\(name): \($0)" }   // oh-my-pi's own words for its other tools
            }
        let text = what ?? (name.isEmpty ? "this" : name)
        return "Allow " + (text.count > 120 ? String(text.prefix(119)) + "…" : text) + "?"
    }

    /// What a Codex patch does with its files, and first what it deletes: "deleting b.swift, editing a.swift, c.swift".
    private static func patching(_ patch: String, _ short: (String) -> String) -> String? {
        let files = patched(patch)
        let does = [("Delete", "deleting"), ("Update", "editing"), ("Add", "writing")].compactMap { action, verb in
            let names = files.filter { $0.action == action }.map { short($0.file) }
            return names.isEmpty ? nil : verb + " " + names.joined(separator: ", ")
        }
        return does.isEmpty ? nil : does.joined(separator: ", ")
    }
    static func patched(_ patch: String) -> [(action: Substring, file: String)] {
        patch.matches(of: /(?m)^\*\*\* (Add|Update|Delete) File: (.+)$/).map { ($0.1, oneLine(String($0.2))) }
    }

    /// Returns the labels of the answers that an AskUserQuestion dialog offers, but only for one question with one
    /// answer to pick, where a single click says everything. A dialog of several questions, or one that takes several
    /// answers, is answered in the agent.
    public static func choices(_ notification: JSONValue) -> [String]? {
        guard notification["notification_type"]?.string == "permission_request",
            notification["tool_name"]?.string == "AskUserQuestion",
            let questions = notification["tool_input"]?["questions"]?.array, questions.count == 1,
            questions[0]["multiSelect"]?.bool != true
        else { return nil }
        let labels = questions[0]["options"]?.array?.compactMap { $0["label"]?.string.map(oneLine) } ?? []
        return labels.isEmpty || labels.contains(where: \.isEmpty) ? nil : labels
    }

    /// Returns what each of `choices` means, in the agent's words, in the same order. nil when it explains none.
    public static func choiceNotes(_ notification: JSONValue) -> [String]? {
        guard choices(notification) != nil else { return nil }
        let options = notification["tool_input"]?["questions"]?.array?.first?["options"]?.array ?? []
        let notes = options.map { $0["description"]?.string.map(oneLine) ?? "" }
        return notes.allSatisfy(\.isEmpty) ? nil : notes
    }

    /// Returns what a dialog asks, question by question. One with no answers to pick takes the user's own words. nil
    /// for a dialog Kelp can't show whole (a question asked twice, an answer with no words).
    public static func questions(_ notification: JSONValue) -> [SessionQuestion]? {
        guard notification["notification_type"]?.string == "permission_request",
            notification["tool_name"]?.string == "AskUserQuestion",
            let asked = notification["tool_input"]?["questions"]?.array, !asked.isEmpty
        else { return nil }
        let questions = asked.compactMap { one -> SessionQuestion? in
            let options = (one["options"]?.array ?? []).map {
                SessionQuestion.Option(
                    label: $0["label"]?.string ?? "", about: $0["description"]?.string.map(oneLine) ?? "")
            }
            guard let question = one["question"]?.string, !question.isEmpty,
                !options.contains(where: { $0.label.isEmpty })
            else { return nil }
            return SessionQuestion(question: question, options: options, several: one["multiSelect"]?.bool == true)
        }
        return questions.count == asked.count && Set(questions.map(\.question)).count == asked.count ? questions : nil
    }

    /// Whether a permission's question shows everything it would allow. A question cut short, or a command of several
    /// lines, doesn't, so it is answered in the agent's own dialog, never with one click on a banner or the Dock.
    public static func shownWhole(_ question: String) -> Bool { !question.hasSuffix("…?") }

    /// Returns the whole command a permission asks to run, or what a Codex patch does with each file, when its question
    /// shows only a part. nil for one too long to read on a card.
    public static func asksWhole(_ notification: JSONValue) -> String? {
        guard notification["notification_type"]?.string == "permission_request",
            !shownWhole(permissionAsk(notification)), let command = notification["tool_input"]?["command"]?.string
        else { return nil }
        let whole: String? =
            switch notification["tool_name"]?.string {
            case "Bash": command.trimmingCharacters(in: .newlines)
            case "apply_patch": patched(command).map { "\($0.action) \($0.file)" }.joined(separator: "\n")
            default: nil
            }
        return whole.flatMap { $0.utf8.count <= 8 << 10 ? $0 : nil }
    }

    /// An agent's own question as its row shows it.
    public static func asked(_ question: String) -> String {
        let line = oneLine(question)
        return line.count > 126 ? String(line.prefix(125)) + "…" : line
    }

    private static func oneLine(_ text: String) -> String {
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
        return said.merging([summary: Hooks.asked(told)]) { whole, _ in whole }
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
    /// (`Hooks.shownWhole`). A question of the agent's own is none, whatever it speaks of, nor is one that only its
    /// terminal takes an answer to: it has no `questionId`, and of Crush's the report says that its dialog wasn't read.
    public var asksPermission: Bool {
        if let own = questions?.first, Hooks.asked(own.question) == summary { return false }
        let summary = summary.lowercased()
        return status == .waiting && questionId != "" && Hooks.shownWhole(self.summary) && asksWhole == nil
            && self.summary != AgentMenu.crushsReport
            && (["permission", "approve", "allow"].contains { summary.contains($0) } || PasswordAsk.asks(self.summary))
    }
}
