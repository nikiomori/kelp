import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// An agent's sign-in, seen on its screen: what is sent waits for it, and a key typed there ends the wait.

private let login = "Please login with your Factory account to continue."

/// An agent with no account shows its sign-in, which only its terminal does. What was sent isn't typed into it: it is
/// held in sight, and stays the user's to send, because the sign-in's next screen looks like any other.
@Test func aSignInOnTheScreenHoldsWhatIsSent() async throws {
    let a = try await Asked(asker("droid", login, ends: "RET"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Fix it", enter: true))
    try #require(try await waitFor(15) { try await a.row()?.next == ["Fix it"] })
    let row = try #require(try await a.row())
    #expect(row.status == .waiting && row.summary == "Not signed in" && row.choices == nil && row.nextHeld == 1)
    let chat = try await a.w.c.call(SessionConversation(id: a.id))
    #expect(chat?.asksFirst == true && chat?.signIn == true)
    #expect(a.pressed == nil)

    try #require(a.w.d.sessions.existing(a.id)).userInput(Data("\r".utf8))
    #expect(try await waitFor(10) { try await a.row()?.status == .idle })
    let after = try await a.row()
    #expect(after?.summary == "" && after?.next == ["Fix it"])
    #expect(try await a.w.c.call(SessionConversation(id: a.id))?.asksFirst == nil)
    #expect(a.pressed == "RET;")
}

/// From the first of its words to the look at its screen nothing is typed.
@Test func nothingIsTypedBeforeTheLook() async throws {
    let a = try await Asked(asker("droid", "ready", ends: "never"))
    defer { a.w.d.stop() }
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.state.withLock { $0.readyForText(submits: true) } })
    let ready = live.state.withLock { st in
        st.dialog.saysSignIn = true
        return st.readyForText(submits: true)
    }
    #expect(!ready)
}

/// Its words leave the output that is kept while it draws on: it is over at a key typed there, not before.
@Test func aSignInStandsTillAKeyIsTyped() async throws {
    let a = try await Asked(asker("codex", "  Choose how you want to use Codex.", ends: "never"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == "Not signed in" })
    let looks = try #require(a.w.d.sessions.existing(a.id)).state.withLock { st in
        [false, true].map { typed in
            (st.typedYet, st.logSize) = (typed, st.logSize + 1)
            return st.dialogDue(now: .distantFuture) != nil
        }
    }
    #expect(looks == [false, true])
}

/// A message that went in before the sign-in was drawn doesn't hide it.
@Test func aSignInDrawnAfterAMessageIsSeen() async throws {
    let a = try await Asked(asker("droid", "Loading", then: login, ends: "never"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Go", enter: true))
    #expect(try await waitFor(20) { try await a.row()?.summary == "Not signed in" })
}

/// An update of Kelp's service in the middle of a sign-in still sees its end.
@Test func aSignInGoesOverAnUpdate() async throws {
    let a = try await Asked(asker("droid", login, ends: "RET"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == "Not signed in" })
    let next = try Daemon(root: a.w.root)
    try next.start(adopting: try #require(a.w.d.handOver()) as Handover)
    defer { next.stop() }
    let live = try #require(next.sessions.existing(a.id))
    #expect(try await waitFor(10) { live.signsIn })
    live.userInput(Data("\r".utf8))
    #expect(try await waitFor(10) { live.snapshot.status == .idle && live.snapshot.summary.isEmpty })
}

/// One that reports its sign-in reports the end of it too, and what was held for it goes in by itself.
@Test func whatWaitedForAReportedSignInIsSentAfterIt() async throws {
    let a = try await Asked(
        asker("asker", "ready", reports: blocked("Sign in to it", kind: "auth"), ends: "RET", after: "idle"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Go", enter: true))
    try #require(try await waitFor(15) { try await a.row()?.next == ["Go"] })
    #expect(try await a.w.c.call(SessionConversation(id: a.id))?.signIn == true)
    #expect(a.pressed == nil)
    try #require(a.w.d.sessions.existing(a.id)).userInput(Data("\r".utf8))
    #expect(try await waitFor(15) { a.pressed == "RET;G;o;RET;" })
    let after = try await a.row()
    #expect(after?.next == nil && after?.nextHeld == nil)
}

/// Pi has a prompt with no provider too, and its words stay above it after a sign-in: a key typed there ends the wait.
@Test func aSignInAboveAPromptEndsWithAKeyThere() async throws {
    let words = "Warning: No models available. Use /login to log into a provider."
    let a = try await Asked(asker("pi", words, then: words + "\n> /", ends: "never"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == "Not signed in" })
    try #require(a.w.d.sessions.existing(a.id)).userInput(Data("/".utf8))
    #expect(try await waitFor(10) { try await a.row()?.status == .idle })
}

/// The words in a line of something else hold nothing back.
@Test func whatOnlyMentionsASignInHoldsNothing() async throws {
    let a = try await Asked(asker("droid", "It said: " + login, ends: "never"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Go", enter: true))
    #expect(try await waitFor(15) { a.pressed == "G;o;RET;" })
    #expect(a.told.isEmpty)
}
