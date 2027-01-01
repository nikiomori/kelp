import Core
import CoreUsage
import Foundation
import SwiftUI
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let hour = 3600.0, week = 7 * 86400.0
/// A week 60 % gone: it began 100.8 hours ago and resets in 67.2.
private let weekLine = UsageView.Line(
    label: "Week", used: 0.46, resets: "Fri 19:11", resetAt: now + 0.4 * week, window: week, kind: "week")
private let start = now - 0.6 * week, reset = now + 0.4 * week

private func series(_ outlook: PlanOutlook, history: [(Double, Double)] = [], line: UsageView.Line = weekLine)
    -> LimitSeries
{
    LimitSeries.of(
        UsageView.Row(id: "claude", name: "Claude", fullName: "Claude Code", readAt: now - 60), line: line,
        outlook: outlook,
        history: history.map { UsageLimitHistory.Point(at: (now - $0.0 * hour).timeIntervalSince1970, percent: $0.1) },
        now: now)
}

/// A limit's line: from its window's start at 0 through the readings kept in that window (an older window's left
/// out) to the one read now; then where its pace leads; and while it is used up, until its reset.
@MainActor
@Test(arguments: [
    // (readings' hours before now with their percent, outlook, points read, where the pace ends, used up from)
    ([(150.0, 2.0), (50, 20), (20, 40)], PlanOutlook.atReset(77), 4, LimitSeries.Point(at: reset, percent: 77), nil),
    (
        [], PlanOutlook.fullBefore(now + 9 * hour), 2, LimitSeries.Point(at: now + 9 * hour, percent: 100),
        now + 9 * hour
    ),
    ([(60.0, 30.0)], PlanOutlook.unknown, 3, nil, nil),
    ([], PlanOutlook.usedUp(back: reset), 2, nil, now - 60)
])
func aLimitsLineRunsThroughItsWindow(
    readings: [(Double, Double)], outlook: PlanOutlook, points: Int, ahead: LimitSeries.Point?, outFrom: Date?
) {
    let limit = series(outlook, history: readings)
    #expect(limit.read.count == points)
    #expect(limit.read.first == LimitSeries.Point(at: start, percent: 0))
    #expect(limit.read.last == LimitSeries.Point(at: now - 60, percent: 46))
    #expect(limit.ahead.last == ahead)
    #expect(limit.out?.lowerBound == outFrom)
    #expect(limit.start == start && limit.reset == reset && limit.id == "claude|week")
}

/// Without a known window there is only the reading now: no start, no reset, nothing to draw a line through.
@MainActor @Test func aLimitWithoutAKnownWindowIsOnlyItsReading() {
    var line = weekLine
    line.window = nil
    let limit = series(.unknown, history: [(10, 20)], line: line)
    #expect(limit.read.count == 1 && limit.start == nil && limit.reset == reset)
}

/// What a limit reads at a moment the pointer picks: along its readings, then along its pace, used up until its
/// reset, its next window after that, and nothing before its window.
@MainActor
@Test(arguments: [
    (-0.7 * week, LimitSeries.Reading.unknown),
    (-0.3 * week, LimitSeries.Reading.percent(23)),   // halfway from 0 to the 46 read now
    (4.5 * hour, LimitSeries.Reading.percent(73)),   // halfway on to full, 9 hours on
    (20 * hour, LimitSeries.Reading.out),
    (0.5 * week, LimitSeries.Reading.after)
])
func aLimitReadsAtTheMomentPointed(offset: Double, reading: LimitSeries.Reading) {
    let limit = series(.fullBefore(now + 9 * hour))
    switch (limit.value(at: now + offset), reading) {
    case (.percent(let got), .percent(let want)): #expect(abs(got - want) < 0.5)
    case (let got, let want): #expect(got == want)
    }
}

/// The key names the hour under the pointer, so it hears of each hour once and of nothing within one: filling it is
/// what a move over the chart costs. It hears when the pointer leaves the chart too.
@MainActor @Test func theKeyHearsOfEachHourOnce() {
    final class Key { var pointed: Date?, told: [Date?] = [] }
    let key = Key()
    let pointed = Binding(get: { key.pointed }, set: { (key.pointed, key.told) = ($0, key.told + [$0]) })
    let first = Calendar.current.dateInterval(of: .hour, for: now)?.start ?? now
    for minute in stride(from: 5.0, to: 5 * 60, by: 5) { PlansChart.tell(pointed, first + minute * 60) }
    PlansChart.tell(pointed, nil)
    let hours: [String?] = (0..<5).map { PlansChart.moment(first + Double($0) * hour) } + [nil]
    #expect(key.told.map { $0.map(PlansChart.moment) } == hours)
}

/// The chart runs from the start of the day the earliest window of the last week began to the end of the day the
/// last reset of the next week comes. A month that began before, or resets after, runs off its edges.
@MainActor @Test func theChartSpansTheWeeksAroundNow() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = try #require(TimeZone(identifier: "UTC"))
    let at = { (day: Int, hour: Int) in
        try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
    }
    let now = try at(17, 1)
    func limit(_ start: Date, _ reset: Date) -> LimitSeries {
        LimitSeries(
            id: "\(start)", agent: "a", line: weekLine, outlook: .unknown, read: [], ahead: [], out: nil, start: start,
            reset: reset)
    }
    let limits = [
        limit(try at(12, 19), try at(19, 19)), limit(try at(15, 5), try at(22, 5)), limit(try at(1, 6), try at(31, 6))
    ]
    #expect(LimitSeries.domain(limits, now: now, calendar: cal) == (try at(12, 0))...(try at(23, 0)))
    // Only the month: the week around now.
    #expect(LimitSeries.domain([limits[2]], now: now, calendar: cal) == (try at(10, 0))...(try at(25, 0)))
}

/// A line is cut where it leaves the chart, ending on the edge at the percent it has there.
@Test func aLineIsCutAtTheChartsEdges() {
    let points = [
        LimitSeries.Point(at: now - 10 * hour, percent: 0), LimitSeries.Point(at: now, percent: 50),
        LimitSeries.Point(at: now + 10 * hour, percent: 100)
    ]
    let cut = LimitSeries.clipped(points, to: (now - 5 * hour)...(now + 5 * hour))
    #expect(cut.map(\.percent) == [25, 50, 75])
    #expect(cut.first?.at == now - 5 * hour && cut.last?.at == now + 5 * hour)
}

/// The key's words: where the pace ends, and what follows a reset by the window's length.
@MainActor @Test func theKeySaysWhereThePaceEnds() {
    #expect(PlanOutlook.atReset(92.6).pace(now: now) == "≈ 93% at reset")
    #expect(
        PlanOutlook.fullBefore(now + 9 * hour).pace(now: now) == "Full \(ResetTime.shown(now + 9 * hour, now: now))")
    #expect(PlanOutlook.usedUp(back: nil).pace(now: now) == "Used up" && PlanOutlook.unknown.pace(now: now) == "—")
    #expect(LimitSeries.next(week) == "new week" && LimitSeries.next(30 * 86400) == "new month")
    #expect(LimitSeries.next(5 * hour) == "new window")
}
