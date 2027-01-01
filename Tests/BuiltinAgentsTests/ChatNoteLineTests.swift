import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

// How the lines nobody said read, and that they don't pass for work.

private let start = Date(timeIntervalSince1970: 1_000_000)

private func turn(_ id: String, _ role: SessionConversation.Role, _ note: ChatNotice? = nil)
    -> SessionConversation.Turn
{
    var turn = SessionConversation.Turn(id: id, role: role, text: id, at: start)
    turn.ended = role == .agent ? start + 60 : nil
    turn.note = note
    return turn
}
private func note(_ kind: ChatNotice.Kind, _ text: String? = nil, _ change: (inout ChatNotice) -> Void = { _ in })
    -> ChatNotice
{
    var note = ChatNotice(kind, text)
    change(&note)
    return note
}

@Test(arguments: [
    (note(.goalChecked, "Two fail."), "Goal checked: not met yet. Two fail."),
    (note(.goalMet) { ($0.checks, $0.seconds) = (3, 4320) }, "Goal met after 3 checks, in 1 hr, 12 min"),
    (note(.goalMet) { ($0.checks, $0.seconds) = (1, 60) }, "Goal met after 1 check, in 1 min"),
    (note(.goalMet), "Goal met"),
    (note(.compacted) { ($0.before, $0.after) = (412_000, 38_000) }, "Conversation compacted, 412k to 38k tokens"),
    (note(.message, "Wait.") { $0.from = "Reviewer" }, "Reviewer: Wait."),
    (
        note(.model, "claude-sonnet-5-6") { ($0.from, $0.busy) = ("claude-opus-5-6", true) },
        "Opus 5.6 is busy. This turn goes on with Sonnet 5.6."
    ),
    (note(.model, "claude-sonnet-5-6"), "This turn goes on with Sonnet 5.6."),
    (note(.said, "Goal paused"), "Goal paused"), (note(.recap, "The queue is next."), "Recap: The queue is next."),
    (note(.requestFailed, "429"), "Request failed: 429"),
    (note(.requestFailed, "429") { $0.times = 3 }, "Request failed 3 times: 429")
])
@MainActor func aNoteInWords(note: ChatNotice, words: String) { #expect(ChatNoteLine.words(note) == words) }

@Test func aNoteAfterTheAnswerLeavesItTheLast() {
    let turns = [turn("ask", .user), turn("did", .did), turn("answer", .agent), turn("met", .did, note(.goalMet))]
    let answers = ChatAnswer.all(turns, working: false)
    #expect(answers["answer"]?.last == true && answers["answer"]?.goesOn == false)
    #expect(ChatItem.all(turns, answers).map(\.id) == ["ask", ChatFold.id(of: "answer"), "answer", "met"])
}

@Test func aNoteAloneIsNoWorkToFold() {
    let turns = [turn("ask", .user), turn("note", .did, note(.compacted)), turn("answer", .agent)]
    #expect(ChatItem.all(turns, ChatAnswer.all(turns, working: false)).map(\.id) == ["ask", "note", "answer"])
}
