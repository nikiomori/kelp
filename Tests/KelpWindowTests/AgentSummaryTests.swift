import Core
import Foundation
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// The row over the projects counts each chat once: who works, who went quiet, who waits at a limit, who finished
/// unread; asking and failed are the capsule's. Each count says less as room runs out, its number last.
@MainActor @Test func summaryCountsEachChatOnce() {
    let now = Date()
    func chat(_ status: AgentStatus, ago: TimeInterval = 0) -> Session {
        var s = Session(cwd: "/", command: "claude", agent: "claude", status: status)
        s.statusAt = now.addingTimeInterval(-ago)
        return s
    }
    let long = chat(.working, ago: 720), short = chat(.working, ago: 30)
    var quiet = chat(.working)
    quiet.quietSince = now.addingTimeInterval(-34 * 60)
    var limited = chat(.done)
    limited.limitHit = LimitHit(kind: "5-hour", resets: "3pm")
    var stopped = limited   // nobody has said how it goes on: the capsule counts it
    (stopped.id, stopped.status) = ("stopped", .paused)
    limited.limitHit?.settled = true
    var done = chat(.done)
    done.unread = true
    let asking = chat(.waiting), shell = Session(cwd: "/", command: "zsh", agent: "shell", status: .working)
    let counts = SummaryCounts(
        chats: [short, long, quiet, limited, stopped, done, asking, shell], done: [done, limited, stopped, asking])

    #expect(counts[.working].map(\.id) == [long.id, short.id])   // the longest at work first: a click starts there
    #expect(counts[.quiet].map(\.id) == [quiet.id])
    #expect(counts[.limit].map(\.id) == [limited.id])
    #expect(stopped.wantsYou && !limited.wantsYou)
    #expect(counts[.done].map(\.id) == [done.id])
    let working = counts.words(.working, now: now)
    #expect(working[0].hasPrefix("2 working · ") && working[1] == "2 working" && working[2] == "2")
    #expect(counts.words(.limit, now: now) == ["1 at limit", "1 at limit", "1"])
    #expect(counts.words(.done, now: now).last == "1")
    let fresh = SummaryCounts(chats: [short], done: [])
    #expect(fresh.words(.working, now: now)[0] == "1 working")   // under a minute: no time

    #expect(AttentionQueue.next(in: counts[.working], after: long.id)?.id == short.id)
    #expect(AttentionQueue.next(in: counts[.working], after: nil)?.id == long.id)
    #expect(AttentionQueue.next(in: counts[.quiet], after: quiet.id) == nil)
}

/// Looking at a chat reads its result, also after its agent was paused since (a restart): otherwise it stays under
/// "Done, not looked at" however often it's opened. A question, a failure and a turn cut short stay.
@Test func lookingReadsAResult() {
    func chat(_ status: AgentStatus, exit: Int? = nil, cut: Bool = false, answered: Bool? = nil) -> Session {
        var s = Session(cwd: "/", command: "claude", agent: "claude", status: status)
        s.unread = true
        s.exitCode = exit
        s.answered = answered
        if cut { s.interruptedAt = Date() }
        return s
    }
    let rows: [(String, Session, Bool)] = [
        ("done", chat(.done), true),
        ("paused with its result", chat(.paused), true),
        ("paused after a failed exit", chat(.paused, exit: 1), true),
        ("ended cleanly", chat(.exited, exit: 0), true),
        ("asks", chat(.waiting), false),
        ("failed", chat(.error), false),
        ("ended with an error", chat(.exited, exit: 1), false),
        ("cut short", chat(.paused, cut: true), false),
        ("working", chat(.working), false),
        ("answered, its tests run", chat(.working, answered: true), true)
    ]
    for (name, session, reads) in rows {
        #expect(session.readOnSight == reads, "\(name)")
        var read = session
        read.unread = false
        #expect(!read.readOnSight, "\(name), read")
    }
}
