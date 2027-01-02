import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// A limit goes by its window's name wherever it stands alone, whatever its agent calls it, and in a sentence a model's
/// name in it stays.
@MainActor
@Test(arguments: [
    ("5-hour", "5 hours", "5-hour"), ("session", "5 hours", "session"), ("weekly", "Week", "weekly"),
    ("Opus weekly", "Week, Opus", "Opus weekly"), ("usage", "Usage", "usage"), ("Fable 5", "Fable 5", "Fable 5")
])
func aLimitGoesByItsName(kind: String, alone: String, inSentence: String) {
    #expect(LimitStop.banner(LimitHit(kind: kind, resets: nil)) == alone && LimitStop.words(kind) == inSentence)
}

/// The row's sentence, and the title of the button that goes on in the same chat, before the reset and after it.
@MainActor @Test func aLimitStopSaysHowToGoOn() throws {
    var s = Session(cwd: "/tmp", command: "codex", agent: "codex", status: .done)
    #expect(LimitStop.laterTitle(s) == nil)
    s.limitHit = LimitHit(kind: "5-hour", resets: nil)
    #expect(LimitStop.laterTitle(s) == nil)   // it didn't say when
    #expect(LimitStop.sentence("Codex", s) == "Codex hit its 5-hour limit.")
    s.limitHit?.resets = "3:40pm"
    let reset = try #require(s.limitHit?.resetAt)
    let before = reset.addingTimeInterval(-7800), clock = LimitStop.clock(reset, now: before)
    #expect(LimitStop.laterTitle(s, now: before) == "Continue at \(clock)")
    #expect(
        LimitStop.sentence("Codex", s, now: before) == "Codex hit its 5-hour limit. It resets at \(clock), in "
            + LimitForecast.duration(7800) + ".")
    #expect(LimitStop.laterTitle(s, now: reset) == "Continue")
    #expect(LimitStop.continues(s) == nil)
    s.continueAt = reset.addingTimeInterval(60)   // when Kelp types it: said as the button did
    #expect(LimitStop.continues(s) == reset && LimitStop.rowLine(s, now: before)?.text == "at \(clock)")
    s.continueAt = reset.addingTimeInterval(600)
    #expect(LimitStop.continues(s) == s.continueAt)
    s.continueAt = nil
    #expect(LimitStop.sentence("Codex", s, now: reset) == "Codex: the limit has reset.")
}
