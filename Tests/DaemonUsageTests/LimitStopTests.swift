import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

private func stopped(_ c: RPCClient, _ s: Session) async throws {
    let said: JSONValue = .obj([
        "notification_type": "stop_failure",
        "message": "You've hit your 5-hour limit · resets 3:40pm (Europe/Helsinki)"
    ])
    _ = try await c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    _ = try await c.call("session.hook", .obj(["id": .string(s.id), "event": "done", "notification": said]))
}

/// A StopFailure that names a plan limit: the record says so, kept in the store, until the agent works again.
@Test func aLimitStaysOnTheRecordUntilTheAgentWorksAgain() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    try await stopped(p.c, s)
    #expect(try await waitFor { try await record()?.status == .done })
    #expect(try await record()?.limitHit?.kind == "5-hour")
    #expect(try await record()?.limitHit?.resets == "3:40pm")
    #expect(try await waitFor { try p.d.store.session(s.id)?.limitHit?.kind == "5-hour" })
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    #expect(try await waitFor { try await record()?.limitHit == nil })
    // A turn that ends any other way says nothing of limits.
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "done"]))
    #expect(try await waitFor { try await record()?.status == .done })
    #expect(try await record()?.limitHit == nil)
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// Put away, it asks for nobody any more, and says so while it runs and once it's paused; the next limit asks again.
@Test func aLimitPutAwayIsSettledUntilTheNext() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    func hit() throws -> LimitHit? { try p.d.store.session(s.id)?.limitHit }
    try await stopped(p.c, s)
    #expect(try await waitFor { try hit() != nil })
    #expect(try hit()?.settled == nil)
    _ = try await p.c.call(SessionSettleLimit(id: s.id))
    #expect(try await waitFor { try hit()?.settled == true })
    #expect(try hit()?.kind == "5-hour")   // its row still says what stopped it
    try await stopped(p.c, s)
    #expect(try await waitFor { try hit().map { $0.settled == nil } == true })
}

/// Handing its work to another agent settles the limit of the one it leaves, which nothing else would.
@Test func handingAStoppedChatOnSettlesItsLimit() async throws {
    let other = AgentManifest(id: "other8", name: "Other", command: "/bin/zsh", args: ["-c", "cat"])
    let p = try daemon(agents: [other])
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, agent: "other8"))
    try await stopped(p.c, s)
    #expect(try await waitFor { try p.d.store.session(s.id)?.limitHit != nil })
    let next = try await p.c.call(SessionHandoff(id: s.id, agent: "other8"))
    #expect(try await waitFor { try p.d.store.session(s.id)?.limitHit?.settled == true })
    #expect(try p.d.store.session(next.id)?.limitHit == nil)
}

/// Told to go on: "continue" once, at its time, while it still stands where the limit left it; taken back, or gone on by
/// itself, nothing is typed.
@Test func continueIsTypedOnceAtItsTime() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: "cat"))
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    func printed() async throws -> String {
        try await p.c.call("session.read", .obj(["id": .string(s.id)])).string ?? ""
    }
    let soon = Date().addingTimeInterval(1)

    // Not without a limit: there's nothing to go on from.
    _ = try await p.c.call(SessionContinueAt(id: s.id, at: soon))
    #expect(try await record()?.continueAt == nil)

    try await stopped(p.c, s)
    #expect(try await waitFor { try await record()?.limitHit != nil })
    _ = try await p.c.call(SessionContinueAt(id: s.id, at: soon.addingTimeInterval(600)))
    #expect(try await record()?.continueAt != nil)
    _ = try await p.c.call(SessionContinueAt(id: s.id, at: nil))   // Cancel
    #expect(try await record()?.continueAt == nil)

    // It went on by itself: what was set goes with the limit.
    _ = try await p.c.call(SessionContinueAt(id: s.id, at: soon.addingTimeInterval(600)))
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    #expect(try await waitFor { try await record()?.continueAt == nil })

    try await stopped(p.c, s)
    #expect(try await waitFor { try await record()?.limitHit != nil })
    _ = try await p.c.call(SessionContinueAt(id: s.id, at: Date()))
    #expect(try await waitFor(10) { try await printed().contains("continue") })
    #expect(try await waitFor { try await record()?.continueAt == nil })
    // A few ticks more, by hand, then a line of the test's own: what a tick typed again would be printed before it.
    let live = try #require(p.d.sessions.live[s.id])
    for _ in 0..<3 { live.tick() }
    _ = try await p.c.call(
        "session.write", .obj(["id": .string(s.id), "base64": .string(Data("after\r".utf8).base64EncodedString())]))
    #expect(try await waitFor(10) { try await printed().components(separatedBy: "after").count - 1 >= 2 })
    #expect(try await printed().components(separatedBy: "continue").count - 1 <= 2)   // once: the terminal's echo and cat's
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

private func state(hooks: HookTransport? = nil) -> LiveSession.State {
    LiveSession.State(
        record: Session(cwd: "/", command: "codex", agent: "codex"),
        manifest: AgentManifest(id: "codex", name: "Codex", command: "codex", hooks: hooks, limitScreen: .codex),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
}
private let words = Data("You've hit your usage limit. Try again at Oct 30, 2026 3:40 PM.".utf8)

/// Codex's hooks tell of no limit, but it reports that its turn failed. After one that ended well the words came from
/// elsewhere, such as a file it read.
@Test(arguments: [("error", "usage"), ("done", nil)])
func codexsLimitCountsByATurnThatFailed(report: String, kind: String?) {
    var s = state(hooks: .codexConfig)
    s.ring = words
    _ = s.newLimits(words)
    s.detector.program(report, by: "codex")
    #expect(s.sync()?.limitHit?.kind == kind && s.record.status.rawValue == report)
}

/// An agent without hooks: the words count by a turn that stopped, not in the middle of one.
@Test func wordsCountOnlyByATurnThatStopped() throws {
    var s = state()
    s.ring = words
    _ = s.newLimits(words)
    #expect(s.record.limitHit == nil)   // still working
    s.detector.hook(.done)
    #expect(s.sync()?.limitHit?.resets == "Oct 30, 2026 3:40 PM")

    var late = state()   // long after they scrolled by
    late.ring = words
    _ = late.newLimits(words)
    late.limitSeen?.at = Date().addingTimeInterval(-60)
    late.detector.hook(.done)
    #expect(late.sync()?.limitHit == nil)

    var after = state()   // the turn stopped a moment before the words came
    after.detector.hook(.done)
    _ = after.sync()
    after.ring = words
    _ = after.newLimits(words)
    #expect(after.record.limitHit?.kind == "usage")
}

/// A turn an API error ended didn't finish: the row says Failed and what went wrong, and the next prompt takes that back.
@Test func aTurnThatFailedSaysSo() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    let said: JSONValue = .obj(["notification_type": "stop_failure", "message": "API Error: 529 overloaded"])
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "done", "notification": said]))
    #expect(try await waitFor { try await record()?.status == .error })
    #expect(try await record()?.summary == "API Error: 529 overloaded")
    #expect(try await record()?.limitHit == nil)
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    #expect(try await waitFor { try await record()?.status == .working })
}

/// With the setting on, every chat a limit stopped goes on a minute after the reset, one stopped before it was on too.
/// Not one the user cancelled or put away, and not after a reset that has passed. Turned off again it takes back what
/// it set, but not what the user said of one chat.
@Test(arguments: ["", "cancelled", "put away", "passed", "no time", "off", "off again", "by hand"])
func everyChatGoesOnAfterItsLimit(but: String) async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    let live = try #require(p.d.sessions.live[s.id])
    _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "done"]))
    #expect(try await waitFor { live.snapshot.status == .done })
    live.hitLimit(.init(kind: "5-hour", percent: 100, resets: but == "no time" ? nil : "in 3h"))
    if but == "put away" { live.settleLimit() }
    if but == "passed" { live.state.withLock { $0.record.limitHit?.at -= 4 * 3600 } }
    p.d.sessions.tick()
    #expect(live.snapshot.continueAt == nil)   // off, as it comes
    if but != "off" { _ = try p.d.settings.set(SettingKeys.continueAfterLimit.key, .bool(true)) }
    p.d.sessions.tick()
    if but == "cancelled" {
        #expect(live.snapshot.continueAt != nil)
        live.continueAt(nil)
        p.d.sessions.tick()
    }
    if ["off again", "by hand"].contains(but) {
        #expect(live.snapshot.continueAt != nil)
        if but == "by hand" { live.continueAt(live.snapshot.limitHit?.goesOnAt) }
        _ = try p.d.settings.set(SettingKeys.continueAfterLimit.key, .bool(false))
        p.d.sessions.tick()
    }
    let at = live.snapshot.continueAt, goes = ["", "by hand"].contains(but)
    #expect((at != nil) == goes && at == (goes ? live.snapshot.limitHit?.goesOnAt : nil))
}

/// An API error that passes (overloaded, a dropped connection): Kelp goes on after a minute, then five, and then waits for
/// someone; a turn that ends well starts the count again. A login or a bill gone isn't tried again.
@Test func anErrorThatPassesGoesOnTwiceInARow() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: staysUp))
    func record() async throws -> Session? {
        try await p.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    /// After a turn that ended so: in how many seconds it goes on, nil if it doesn't.
    func ended(_ error: String?) async throws -> Int? {
        let said: JSONValue? = error.map {
            .obj(["notification_type": "stop_failure", "message": .string("API Error: \($0)"), "error": .string($0)])
        }
        _ = try await p.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
        #expect(try await waitFor { try await record()?.status == .working })
        _ = try await p.c.call(
            "session.hook", .obj(["id": .string(s.id), "event": "done", "notification": said ?? .null]))
        #expect(try await waitFor { try await record()?.status == (error == nil ? .done : .error) })
        return try await record()?.continueAt.map { Int($0.timeIntervalSinceNow.rounded()) }
    }
    func near(_ seconds: Int) -> ClosedRange<Int> { seconds - 10...seconds }   // read a moment after it was set
    #expect(try await ended("overloaded").map(near(60).contains) == true)
    #expect(try await ended("server_error").map(near(300).contains) == true)
    #expect(try await ended("overloaded") == nil)   // twice in a row: someone looks
    #expect(try await ended(nil) == nil)
    #expect(try await ended("overloaded").map(near(60).contains) == true)   // the count started again
    #expect(try await ended("authentication_failed") == nil)
    _ = try await p.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// Without a network a chat that is to go on by itself waits for one, minute by minute: its "continue" would only fail.
@Test func aChatWaitsForTheNetworkToGoOn() async throws {
    let p = try daemon()
    defer { p.d.stop() }
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, command: "cat"))
    let live = try #require(p.d.sessions.live[s.id])
    func printed() async throws -> String {
        try await p.c.call("session.read", .obj(["id": .string(s.id)])).string ?? ""
    }
    p.d.network(isThere: false)
    live.state.withLock { $0.record.continueAt = Date() }
    #expect(try await waitFor(10) { live.snapshot.continueAt.map { $0.timeIntervalSinceNow > 30 } == true })
    #expect(try await !printed().contains("continue"))
    p.d.network(isThere: true)
    live.state.withLock { $0.record.continueAt = Date() }
    #expect(try await waitFor(10) { try await printed().contains("continue") })
    #expect(live.snapshot.continueAt == nil)
}
