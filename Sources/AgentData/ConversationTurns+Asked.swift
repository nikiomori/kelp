import Core
import Foundation

/// What an agent asks with a tool of its own for that, and what the user answered: a line for each question, as in the
/// agent's own terminal, and no step.
extension ConversationTurns.Reader {
    /// A question of a call. Codex's answers name it by its id.
    typealias Asked = (id: String?, question: SessionQuestion)
    private typealias Answered = (question: SessionQuestion, answer: String)

    /// Keeps what a call asks until it is answered. false for a call that does something else.
    mutating func asks(_ name: String?, _ sent: Any?, call: Any?) -> Bool {
        guard ["AskUserQuestion", "ask", "request_user_input"].contains(name), let call = call as? String,
            let sent = sent as? [String: Any], sent["questions"] is [Any] || sent["html"] is String
        else { return false }
        let form = (sent["html"] as? String).flatMap(AskForm.init)
        // What a form explains is said as much as the rest.
        add(form?.about ?? sent["about"] as? String ?? "", role: .agent)
        asked[call] = form?.questions.map { (nil, $0) } ?? Self.questions(sent["questions"])
        return true
    }

    /// Reads what came of such a call.
    mutating func hear(_ entry: [String: Any]) {
        guard let (call, answers) = came(entry) else { return }
        let questions = (asked.removeValue(forKey: call) ?? []).map(\.question)
        let words = JSONL.texts((entry["message"] as? [String: Any])?["content"]).first
        if answers.isEmpty, words?.hasPrefix("Ask interrupted by message") == true {
            closed = questions
        } else {
            answered(questions, answers)
        }
    }

    /// Whether a message of the user's is the answer to oh-my-pi's form, which the message closed. Kelp gives one that
    /// way, with the questions in it when there are several (`Hooks.extensionJS`).
    mutating func answersForm(_ message: String) -> Bool {
        guard let questions = closed else { return false }
        closed = nil
        var answers = questions.count == 1 ? [message] : []
        if questions.count > 1 {
            let found = ChatLines.answers(in: "\n\n" + message, to: questions.map(\.question)) { "\n\n\($0)\n" }
            if found.count == questions.count { answers = found.map(\.answer) }
        }
        answered(questions, Array(zip(questions, answers)))
        return !answers.isEmpty
    }

    /// A question that nobody answered was still said.
    private mutating func answered(_ questions: [SessionQuestion], _ answers: [Answered]) {
        guard answers.contains(where: { !$0.answer.isEmpty }) else {
            return add(questions.map(\.question).joined(separator: "\n\n"), role: .agent)
        }
        for (question, answer) in answers {
            let offered = question.options.map { $0.about.isEmpty ? $0.label : "\($0.label): \($0.about)" }
            let rest = ConversationTurns.rest(offered.joined(separator: "\n"))
            var note = ChatNotice(.answered, question.question, more: rest)
            note.answer = answer
            add(note)
        }
    }

    /// The call an entry says the end of, if it asked something, and the answers.
    private func came(_ entry: [String: Any]) -> (call: String, answers: [Answered])? {
        let message = entry["message"] as? [String: Any], payload = entry["payload"] as? [String: Any]
        switch entry["type"] as? String {
        case "user" where entry["isSidechain"] as? Bool != true:
            let result = entry["toolUseResult"] as? [String: Any], answers = result?["answers"] as? [String: String]
            let blocks = message?["content"] as? [[String: Any]] ?? []
            guard let call = blocks.lazy.compactMap({ $0["tool_use_id"] as? String }).first,
                let questions = asked[call] ?? answers.map({ _ in Self.questions(result?["questions"]) })
            else { return nil }
            return (call, questions.compactMap { one in answers?[one.question.question].map { (one.question, $0) } })
        case "message" where message?["role"] as? String == "toolResult":
            let given = (message?["details"] as? [String: Any])?["answers"]
            let answers = ChatLines.answers(given) { $0["answer"] as? String }
            guard let call = message?["toolCallId"] as? String, asked[call] != nil || !answers.isEmpty else {
                return nil
            }
            return (
                call,
                answers.map { words, answer in
                    let known = asked[call]?.first { $0.question.question == words }?.question
                    let question = known ?? SessionQuestion(question: words, options: [])
                    return (question, message?["toolName"] == nil ? answer : Self.plain(answer, of: question))
                }
            )
        case "response_item" where payload?["type"] as? String == "function_call_output":
            guard let call = payload?["call_id"] as? String, let questions = asked[call] else { return nil }
            let output = (payload?["output"] as? String).flatMap { JSONL.object(Data($0.utf8)) }
            let answers = output?["answers"] as? [String: Any]
            return (
                call,
                questions.compactMap { one in
                    let given = one.id.flatMap { answers?[$0] } as? [String: Any]
                    return (given?["answers"] as? [String]).map { (one.question, Self.plain($0)) }
                }
            )
        case "retained_context":
            // Codex's own models ask from a script, so only what was answered tells of it. What was picked follows the
            // question, with what it means.
            guard let call = payload?["call_id"] as? String, asked[call] == nil else { return nil }
            let answers = ChatLines.answers(payload?["questions"]) { $0["answer"] as? String }
            return (
                call,
                answers.map { words, answer in
                    let question = SessionQuestion(question: String(words.prefix { !$0.isNewline }), options: [])
                    return (question, Self.plain(answer.split(separator: "\n", maxSplits: 1).map(String.init)))
                }
            )
        default: return nil
        }
    }

    /// Codex writes words of one's own as a note, after "None of the above" when they stand alone.
    private static func plain(_ answers: [String]) -> String {
        answers.filter { answers.count == 1 || $0 != "None of the above" }
            .map { $0.trimmingPrefix("user_note: ") }.joined(separator: ", ")
    }

    /// oh-my-pi writes what an answer means as well: "Five — Faster on a good line", "Other: At most four".
    private static func plain(_ answer: String, of question: SessionQuestion) -> String {
        question.options.filter { !$0.about.isEmpty }.reduce(answer) {
            $0.replacingOccurrences(of: "\($1.label) — \($1.about)", with: $1.label)
        }.replacing(/(^|,\ )Other:\ /) { $0.1 }
    }

    private static func questions(_ raw: Any?) -> [Asked] {
        (raw as? [[String: Any]] ?? []).compactMap { one in
            ConversationTurns.question(one).map { (one["id"] as? String, $0) }
        }
    }
}

extension ConversationTurns {
    /// One question as a call of an agent's says it. Crush has its answers in `choices`, and a type for each question.
    static func question(_ one: [String: Any]) -> SessionQuestion? {
        guard let words = one["question"] as? String else { return nil }
        let type = (one["type"] as? String)?.lowercased() ?? ""
        var options = ((one["choices"] ?? one["options"]) as? [[String: Any]] ?? []).compactMap { option in
            (option["label"] as? String).map {
                SessionQuestion.Option(label: $0, about: option["description"] as? String ?? "")
            }
        }
        if type.contains(/^(yes|bool|confirm)/) { options = [.init(label: "Yes"), .init(label: "No")] }
        return SessionQuestion(
            question: words, options: options,
            several: one["multiSelect"] as? Bool == true || type.contains(/^(multi|checkbox)/))
    }
}

extension ChatLines {
    typealias Answer = (question: String, answer: String)

    /// The answers in a list with each one's question.
    static func answers(_ list: Any?, _ answer: ([String: Any]) -> String?) -> [Answer] {
        (list as? [[String: Any]] ?? []).compactMap { one in
            guard let question = one["question"] as? String, let answer = answer(one) else { return nil }
            return (question, answer)
        }
    }

    /// The same in words that have each answer after its question, one question after the other. `head` is how a
    /// question stands there.
    static func answers(in words: String, to questions: [String], _ head: (String) -> String) -> [Answer] {
        var rest = words[...], found: [Answer] = []
        for question in questions.reversed() {
            guard let at = rest.range(of: head(question), options: .backwards) else { continue }
            found.insert((question, String(rest[at.upperBound...])), at: 0)
            rest = rest[..<at.lowerBound]
        }
        return found
    }
}
