import Core
import Foundation
import Testing

// What an agent says as it asks, apart from what Kelp says and from what it asks about, to be read in another language.

private func asks(_ summary: String, _ change: (inout Session) -> Void = { _ in }) -> Session {
    var session = Session(id: "a", cwd: "/p", command: "claude", agent: "claude", status: .waiting)
    session.summary = summary
    change(&session)
    return session
}
private let layouts = SessionQuestion(
    question: "Which layout?", options: [.init(label: "Grid (Recommended)", about: "In columns"), .init(label: "List")])

/// A permission's title is Kelp's own, and the command in it is code, which an answer may name. What the agent says of
/// it is another part, as either may be in English alone.
@Test(
    arguments: [
        (
            asks("Which layout?") { $0.choices = ["Grid (Recommended)", "List"] },
            [AskWords(says: ["Which layout?"], answers: ["Grid", "List"])]
        ),
        (
            asks("Which layout?") { $0.questions = [layouts, .init(question: "Which font?", options: [])] },
            [
                AskWords(says: ["Which layout?", "In columns"], answers: ["Grid", "List"]),
                AskWords(says: ["Which font?"])
            ]
        ),
        (
            asks("Allow touch a.txt?") { ($0.choices, $0.asksNote) = (["Yes", "Always: touch *"], "It makes a file") },
            [
                AskWords(says: [], answers: ["Yes", "Always: touch *"], command: "touch a.txt"),
                .init(says: ["It makes a file"])
            ]
        ),
        (
            asks("Allow touch…?") { ($0.choices, $0.asksWhole) = (["Yes"], "touch a.txt b.txt") },
            [AskWords(says: [], answers: ["Yes"], command: "touch a.txt b.txt")]
        ),
        (
            asks("Allow a second worker?") { ($0.choices, $0.choiceNotes) = (["Yes", "No"], ["It is faster", ""]) },
            [AskWords(says: ["Allow a second worker?", "It is faster"], answers: ["Yes", "No"])]
        ),
        (asks("Allow npm test?"), []), (asks("Fixed the queue.") { $0.status = .done }, [])
    ] as [(Session, [AskWords])])
func whatAnAgentSaysAsItAsks(session: Session, said: [AskWords]) {
    #expect(session.askWords == said)
}

/// An answer as its card said it, with its mark, and several picked at once. The user's own words stay.
@Test(arguments: [
    ("Grid", "Сетка"), ("Grid (Recommended)", "Сетка (Рекомендуется)"), ("Grid, List", "Сетка, Список"),
    ("Grid, but smaller", "Grid, but smaller"), ("Neither", "Neither")
])
func anAnswerIsToldAsItsCardSaidIt(answer: String, told: String) {
    #expect(AskWords.told(answer, ["Grid": "Сетка", "List": "Список"], recommended: "Рекомендуется") == told)
}

@Test func anAnsweredQuestionIsToldAsItsCardSaidIt() {
    var note = ChatNotice(.answered, "Which layout?", more: "Grid (Recommended): In columns: two\nList")
    note.answer = "List"
    #expect(note.askWords == AskWords(says: ["Which layout?", "In columns: two"], answers: ["Grid", "List"]))
    let said = ["Which layout?": "Какой вид?", "In columns: two": "Две колонки", "Grid": "Сетка", "List": "Список"]
    let told = note.told(said)
    #expect((told.text, told.answer) == ("Какой вид?", "Список"))
    #expect(told.more == "Сетка (Recommended): Две колонки\nСписок")
    #expect(note.told([:]) == note && ChatNotice(.goalMet, "Which layout?").askWords == nil)
}
