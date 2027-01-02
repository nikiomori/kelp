import Core
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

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

/// A thought shows as it comes, and once it is over until the conversation has it.
@Test @MainActor func aThoughtShowsUntilTheConversationHasIt() {
    let model = chat([step("make", waits: false)])
    var event = ConversationEvent(session: "a", version: "1")
    event.thinking = .init(text: "The slot has to be freed", since: start)
    model.app.land(event)
    #expect(model.thinksNow == event.thinking)
    // What it runs says more.
    event.running = .init(since: start)
    model.app.land(event)
    #expect(model.thinksNow == nil && model.thinking != nil)
    event.running = nil
    event.thinking?.seconds = 24
    model.app.land(event)
    #expect(model.thinksNow == nil && model.thinking == event.thinking)
    // The same thought in an earlier turn isn't this one.
    var before = ChatModel.Turn(id: "before", role: .agent, text: "Done.", at: start)
    before.thought = .init(text: "The slot has to be freed", seconds: 2)
    let asked = ChatModel.Turn(id: "asked", role: .user, text: "Again", at: start)
    model.show(.init(turns: [before, asked] + model.turns, more: false, known: true))
    #expect(model.thinking == event.thinking)
    var words = ChatModel.Turn(id: "words", role: .agent, text: "First the slot.", at: start)
    words.thought = .init(text: "I look.\n\nThe slot has to be freed", seconds: 24)
    model.show(.init(turns: model.turns + [words], more: false, known: true))
    #expect(model.thinking == nil)
    model.show(.init(turns: [], more: false, known: true))
    model.app.sessions[0].status = .idle
    #expect(model.thinking == nil)
}

/// Its words are there on the window's glass too, where the system's own greys are mixed with what is under them.
@Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) @MainActor func aThoughtIsSeenOnGlass(
    _ look: NSAppearance.Name
) throws {
    let glass = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
    let view = NSHostingView(rootView: ChatThinking(text: "The slot has to be freed first", model: chat([])))
    view.frame = glass.bounds
    let window = NSWindow(contentRect: glass.frame, styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: look)
    window.contentView = glass
    glass.addSubview(view)
    view.layoutSubtreeIfNeeded()
    let drawn = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: drawn)
    let ink = (0..<drawn.pixelsWide).flatMap { x in
        (0..<drawn.pixelsHigh).compactMap { drawn.colorAt(x: x, y: $0) }.filter { $0.alphaComponent > 0.3 }
    }
    // Full white is what the mixed grey comes to: nothing in light, and no grey in dark.
    #expect(ink.count > 100)   // on a screen of 1x too, where the words have a quarter of the points
    #expect(!ink.contains { $0.alphaComponent > 0.9 && $0.brightnessComponent > 0.9 })
}

/// However long a thought is, it takes three lines while it comes, and fewer only while it has fewer.
@Test @MainActor func aThoughtTakesThreeLines() {
    let model = chat([])
    func height(_ text: String) -> CGFloat {
        let view = NSHostingView(rootView: ChatThinking(text: text, model: model).frame(width: 400))
        return view.fittingSize.height
    }
    let three = height("One\nTwo\nThree")
    #expect(height("One") < height("One\nTwo") && height("One\nTwo") < three)
    #expect(height(String(repeating: "The slot has to be freed first. ", count: 60)) == three)
    #expect(height((1...40).map { "Line \($0)" }.joined(separator: "\n")) == three)
}

/// The time beside Stop is the turn's, without what the agent waited for answers; a quiet agent is told of until it
/// writes, which no hook tells.
@Test @MainActor func theTurnHasItsTimeAndItsSilence() {
    let model = chat([step("make", waits: false)])
    (model.app.sessions[0].turnAt, model.app.sessions[0].waited) = (start, 90)
    model.app.sessions[0].quietSince = start
    #expect(model.workedSince == start + 90 && model.quietSince == start)
    model.app.sessions[0].status = .waiting
    #expect(model.workedSince == nil && model.quietSince == nil)
}

@Test(arguments: [(59.6, "1 min"), (119, "1 min"), (840, "14 min"), (3_720, "1 hr, 2 min")])
func wholeMinutes(seconds: Double, words: String) { #expect(ChatAnswer.minutes(seconds) == words) }
