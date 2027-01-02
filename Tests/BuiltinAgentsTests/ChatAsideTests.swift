import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// What Add to Message puts in the next message: the last question and its answer, as a quote.
@Test(
    arguments: [
        ([("Why?", "Because.")], "> Why?\n>\n> Because."),
        ([("Why?", "One.\n\nTwo."), ("And?", "Yes.")], "> And?\n>\n> Yes."),
        ([("Why?", nil)], nil), ([], nil)
    ] as [([(String, String?)], String?)])
func theLastAnswerIsQuoted(said: [(String, String?)], words: String?) {
    let aside = ChatAside(quote: "q", said: said.map { .init(id: $0, question: $0, answer: $1) })
    #expect(aside.words == words)
    #expect(aside.asking?.question == (words == nil ? said.last?.0 : nil))
}

/// With no service the card says so and the question isn't among those answered.
@MainActor @Test func aQuestionThatFailsSaysWhy() async {
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app)
    model.aside = ChatAside(quote: "four seconds")
    await model.ask(aside: "  ")
    #expect(model.aside == ChatAside(quote: "four seconds"))
    await model.ask(aside: "Why?")
    #expect(model.aside?.said.isEmpty == true && model.aside?.failed?.isEmpty == false)
}
