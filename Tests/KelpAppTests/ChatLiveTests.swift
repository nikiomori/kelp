import Core
import Foundation
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

// The live line for an agent that has no hooks to say what it does: its conversation's last step says so.

private let start = Date(timeIntervalSince1970: 1_000_000)

@MainActor private func chat(_ steps: [SessionConversation.Step], after: ChatModel.Turn? = nil) -> ChatModel {
    let app = BareApp().app
    app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "omp", agent: "omp", status: .working)]
    let model = ChatModel(id: "a", app: app)
    var run = ChatModel.Turn(id: "run", role: .did, text: "", at: start)
    run.steps = steps
    model.show(.init(turns: [run] + (after.map { [$0] } ?? []), more: false, known: true))
    return model
}
private func step(_ detail: String, waits: Bool) -> SessionConversation.Step {
    var step = SessionConversation.Step(tool: "Bash", detail: detail, waits: waits ? true : nil)
    step.since = waits ? start : nil
    return step
}

@Test @MainActor func theStepNothingCameOfIsTheOneNow() {
    let model = chat([step("make", waits: false), step("swift test", waits: true)])
    #expect(model.stepNow?.detail == "swift test" && model.stepNow?.since == start)
    model.app.sessions[0].status = .idle
    #expect(model.stepNow == nil)
}

@Test @MainActor func noStepIsNow() {
    #expect(chat([step("make", waits: false)]).stepNow == nil)
    let words = ChatModel.Turn(id: "words", role: .agent, text: "Done.", at: start)
    #expect(chat([step("make", waits: true)], after: words).stepNow == nil)
    // Agents have rows.
    var agents = step("Review it", waits: true)
    agents.helpers = [.init(id: "h", task: "Review it", started: start)]
    #expect(chat([agents]).stepNow == nil)
}

/// An agent that has answered while its tests run on isn't at work: the chat says what its row says.
@Test @MainActor func aChatThatHasAnsweredSaysWhatItsRowSays() {
    let model = chat([step("make", waits: false)])
    #expect(ChatLive(model: model).words == "Working")
    model.app.sessions[0].answered = true
    #expect(ChatLive(model: model).words == "Answered, work still runs")
}

@Test(arguments: [
    ("Bash", "swift test", "Running swift test"), ("Read", "/p/App.swift", "Reading App.swift"),
    ("mcp__docs__search", "retry", "docs: search retry"), ("wait", "", "wait")
])
func aStepInWords(tool: String, detail: String, words: String) { #expect(ChatSteps.words(tool, detail) == words) }

/// While the agent sends a failed request again, the live line says why, how often and when.
@Test(
    arguments: [
        (3, 24, "Request failed 3 times: 429", "Trying again in \(ChatAnswer.took(24))"),
        (3, 0, "Request failed 3 times: 429", "Trying again"), (nil, nil, "Request failed: 429", "Trying again")
    ] as [(Int?, TimeInterval?, String, String)])
func aFailingRequestInWords(times: Int?, wait: TimeInterval?, why: String, next: String) {
    let failing = ConversationEvent.Failing(why: "429", times: times, again: wait.map { start + $0 })
    #expect(ChatNoteLine.words(failing.note) == why && failing.next(at: start, ChatAnswer.took) == next)
}

@Test @MainActor func onlyAnAgentAtWorkTriesAgain() {
    let model = chat([]), failing = ConversationEvent.Failing(why: "429", times: 3)
    var event = ConversationEvent(session: "a", version: "1")
    event.failing = failing
    model.app.land(event)
    #expect(model.failing == failing)
    model.app.sessions[0].status = .idle
    #expect(model.failing == nil)
}
