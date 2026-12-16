import Core
import Foundation
import Testing

@testable import BuiltinAgents

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let week = 7 * 86400.0
/// A week 60 % gone: it began 4.2 days ago and resets in 2.8.
private let weekLine = UsageView.Line(
    label: "Week", used: 0.46, resets: "Fri 19:11", resetAt: now + 2.8 * 86400, window: week, kind: "week")

/// The pace beside a limit's percent is the percent used less the share of the window gone, signed, and missing when
/// the window isn't known.
@MainActor
@Test(arguments: [
    (0.46, 0.6, "pace −14%"),   // behind an even pace
    (0.71, 0.6, "pace +11%"),   // ahead of it
    (0.30, 0.3, "pace 0%")
])
func thePaceIsTheUsedShareLessTheShareOfTheWindowGone(used: Double, gone: Double, words: String) throws {
    let line = UsageView.Line(
        label: "Week", used: used, resets: nil, resetAt: now + (1 - gone) * week, window: week, kind: "week")
    #expect(LimitPlot.pace(line, now: now).map(LimitPlot.paceText) == words)
}

@MainActor @Test func noWindowNoPace() {
    var line = weekLine
    line.window = nil
    #expect(LimitPlot.pace(line, now: now) == nil)
}

/// A limit's plot: the readings inside its window (old windows' left out) and the card's own figure last, the even
/// pace from the window's start to its reset, and where its pace ends. Without a known window, or with fewer than two
/// readings in it, there is no plot and the card keeps its bar.
@MainActor
@Test(arguments: [
    // (readings' hours before now with their percent, outlook, points in the line, where the pace ends)
    (
        [(150.0, 2.0), (50, 20), (20, 40)], PlanOutlook.atReset(77), 3,
        LimitPlot.Point(at: now + 2.8 * 86400, percent: 77)
    ),
    ([(30.0, 30.0)], PlanOutlook.fullBefore(now + 9 * 3600), 2, LimitPlot.Point(at: now + 9 * 3600, percent: 100)),
    ([(110.0, 10.0), (60, 30)], PlanOutlook.unknown, 2, nil),
    ([(200.0, 5.0)], PlanOutlook.atReset(77), 0, nil),   // its one reading is from the window before: no plot
    ([], PlanOutlook.atReset(77), 0, nil)
])
func aLimitsPlotHoldsItsWindowsReadingsAndWherePaceEnds(
    readings: [(Double, Double)], outlook: PlanOutlook, points: Int, ahead: LimitPlot.Point?
) {
    let history = readings.map { UsageLimitHistory.Point(at: (now - $0.0 * 3600).timeIntervalSince1970, percent: $0.1) }
    let plot = LimitPlot.of(weekLine, history: history, outlook: outlook, readAt: now - 60, now: now)
    #expect(plot?.used.count ?? 0 == points)
    guard let plot else { return }
    #expect(plot.start == now - 4.2 * 86400 && plot.reset == now + 2.8 * 86400)
    #expect(plot.used.last == LimitPlot.Point(at: now - 60, percent: 46))
    #expect(plot.ahead == ahead)
    #expect(plot.fullBefore == (outlook.urgency == 1))
    #expect(abs(plot.nowShare - 0.6) < 0.0001)
}

@MainActor @Test func aLimitWithoutAKnownWindowHasNoPlot() {
    let history = [UsageLimitHistory.Point(at: (now - 3600).timeIntervalSince1970, percent: 40)]
    for line in [
        UsageView.Line(label: "Week", used: 0.46, resets: nil, resetAt: nil, window: week, kind: "week"),
        UsageView.Line(label: "Daily", used: 0.46, resets: "x", resetAt: now + 3600, window: nil, kind: "daily")
    ] {
        #expect(LimitPlot.of(line, history: history, outlook: .unknown, readAt: now, now: now) == nil)
    }
}

/// Under the chart the outlook is short, because the chart draws the pace: no "at this pace", no "resets".
@MainActor @Test func theWordsUnderTheChartLeaveOutWhatItDraws() {
    #expect(PlanOutlook.atReset(76.6).chartText(weekLine, now: now) == "About 77% at reset · Fri 19:11")
    let full = now + 9 * 3600
    #expect(
        PlanOutlook.fullBefore(full).chartText(weekLine, now: now)
            == "Full around \(ResetTime.shown(full, now: now))")
}
