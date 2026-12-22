import Core
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

private func question(_ words: String, several: Bool = false) -> SessionQuestion {
    .init(question: words, options: ["a", "b", "c"].map { .init(label: $0) }, several: several)
}

/// Questions are gone through in order, each needs an answer, and what was picked is there again after Back.
@Test func severalQuestionsAreAnsweredInTurn() {
    var sheet = ChatSheet([question("One?"), question("Two?", several: true), question("Three?")])
    sheet.forward()
    #expect(sheet.index == 0 && sheet.answers == nil)   // not answered yet
    sheet.tick(1)
    sheet.tick(2)   // one answer: it takes the place of the one before
    sheet.forward()
    #expect(sheet.index == 1 && !sheet.isLast && sheet.title.contains("Two?"))
    for option in [2, 0, 1, 1] { sheet.tick(option) }
    sheet.forward()
    sheet.say("something else")
    #expect(sheet.isLast && sheet.answers == ["One?": ["c"], "Two?": ["a", "c"], "Three?": ["something else"]])
    sheet.tick(0)   // a pick takes the place of the words
    #expect(sheet.answers?["Three?"] == ["a"])
    sheet.back()
    #expect(sheet.isTicked(0) && !sheet.isTicked(1) && sheet.isTicked(2))
    sheet.back()
    sheet.back()
    #expect(sheet.index == 0 && sheet.isTicked(2))
}

/// The arrows pick in a question of one answer, starting with the first; where several can be ticked they do nothing.
@Test(arguments: [(false, [1], [0]), (false, [1, 1], [1]), (false, [1, -1], [2]), (true, [1, 1], [])])
func theArrowsPickOneAnswer(several: Bool, keys: [Int], ticked: [Int]) {
    var sheet = ChatSheet([question("One?", several: several)])
    for key in keys { sheet.move(key) }
    #expect((0..<3).filter(sheet.isTicked) == ticked && sheet.title == "One?")
}

extension OneAtATime {
    /// A message waits only while the agent is in the middle of a turn it hasn't answered.
    @Test func aMessageWaitsOnlyForATurnUnderWay() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        func holds(_ status: AgentStatus, answered: Bool? = nil) -> Bool {
            var session = Session(id: "a", cwd: "/p", command: "claude", agent: "claude", status: status)
            session.answered = answered
            app.sessions = [session]
            return model.holdsMessages
        }
        #expect(holds(.working) && !holds(.working, answered: true) && !holds(.done) && !holds(.waiting))
    }

    /// Several questions show in the chat; words typed answer the one shown and go on to the next.
    @Test func typedWordsAnswerTheQuestionShown() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var session = Session(id: "a", cwd: "/p", command: "claude", agent: "claude", status: .waiting)
        session.summary = "One?"
        session.questions = [question("One?"), question("Two?")]
        app.sessions = [session]
        await model.arm("One?")
        #expect(model.asks == .look && model.waitsForAnswer && model.sheet?.index == 0)
        #expect(await model.send("my own answer"))
        #expect(model.sheet?.index == 1)
        model.sheet?.back()
        #expect(model.sheet?.typed == "my own answer")
        await model.arm(nil)
        #expect(model.sheet == nil)
    }

    /// What an agent asks before it starts (Pi's "Trust project folder?") is the terminal's: words sent from the chat
    /// wait for its answer, and close nothing.
    @Test func whatIsAskedFirstIsTheTerminals() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var session = Session(id: "a", cwd: "/p", command: "pi", agent: "pi", status: .waiting)
        session.summary = "Trust project folder?"
        app.sessions = [session]
        #expect(model.asks == .look)
        model.show(.init(turns: [], more: false, known: false, asksFirst: true))
        #expect(model.asks == nil && model.asksFirst)
        app.sessions[0].status = .exited   // it was told No
        #expect(!model.asksFirst)
    }
}
