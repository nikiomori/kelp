import Core
import CoreUsage
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// The readings of a limit as `usage.get` hands them in, one by one: a reading is kept unless it comes within two
/// minutes of the last, or says the same within ten; a window and a day back, old ones go. A new LimitHistory on the
/// same store (a restarted daemon) finds what was kept.
@Test func aLimitsReadingsAreKeptForItsWindowAndOutlastARestart() throws {
    let store = try Store()
    let history = LimitHistory(store: store)
    let t0 = 1_800_000_000.0, day = 86400.0
    // (seconds after t0, percent, kept points after it, as seconds after t0)
    let steps: [(Double, Double, [Double])] = [
        (0, 40, [0]),
        (60, 41, [0]),   // within two minutes of the last
        (300, 40, [0]),   // says the same within ten
        (300, 42, [0, 300]),
        (900, 42, [0, 300, 900]),   // the same, but ten minutes on: a flat stretch keeps its points
        (8 * day + 1, 5, [300, 900, 8 * day + 1])   // a week and a day on: the first is gone
    ]
    for (after, percent, kept) in steps {
        let at = t0 + after
        let usage = UsageGet.Result(
            claude: [], codex: [], plans: ["grok": [UsageGet.Limit(kind: "week", percent: percent, resets: "in 3d")]],
            plansReadAt: ["grok": at])
        history.record(usage.readings(now: Date(timeIntervalSince1970: at)), now: Date(timeIntervalSince1970: at))
        #expect(history.all()["grok|week"]?.map { $0.at - t0 } == kept, "at +\(after)")
    }
    #expect(LimitHistory(store: store).all() == history.all())
}

/// A limit whose window isn't known draws no line, so none of its readings is kept, and a limit no longer read goes
/// once its readings are older than a week and a day.
@Test func onlyLimitsWithAWindowAreKeptAndAnUnreadOneGoes() throws {
    let history = LimitHistory(store: try Store())
    let t0 = 1_800_000_000.0
    func read(_ limits: [UsageGet.Limit], at: Double) {
        let usage = UsageGet.Result(claude: [], codex: [], plans: ["gemini": limits], plansReadAt: ["gemini": at])
        history.record(usage.readings(now: Date(timeIntervalSince1970: at)), now: Date(timeIntervalSince1970: at))
    }
    read(
        [
            UsageGet.Limit(kind: "daily", percent: 10, resets: nil),
            UsageGet.Limit(kind: "week", percent: 10, resets: nil)
        ],
        at: t0)
    #expect(Set(history.all().keys) == ["gemini|week"])
    read([UsageGet.Limit(kind: "session", percent: 1, resets: nil)], at: t0 + 9 * 86400)
    #expect(Set(history.all().keys) == ["gemini|session"])
}

@Test func theLimitsHistoryIsAnsweredOverRPC() async throws {
    let d = try Daemon(root: tmp())
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    let usage = UsageGet.Result(
        claude: [], codex: [], plans: ["grok": [UsageGet.Limit(kind: "week", percent: 12, resets: nil)]],
        plansReadAt: ["grok": at.timeIntervalSince1970])
    d.agentUsage.limitHistory.record(usage.readings(now: at), now: at)
    let answer = try await d.handle("usage.limitHistory", .obj([:]), conn: -1)
    #expect(answer["limits"]?["grok|week"]?.array?.first?["percent"]?.number == 12)
}
