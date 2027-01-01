import AppKit
import Core
import CoreUsage
import DesignKit
import Foundation
import SwiftUI
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

@MainActor @Test func usageNamesClaudeModelsAsClaudeCodeDoes() {
    #expect(UsageReportView.model("claude-opus-5-5") == "Opus 5.5")
    #expect(UsageReportView.model("claude-haiku-4-5-20251001") == "Haiku 4.5")
    #expect(UsageReportView.model("claude-opus-5") == "Opus 5")
    #expect(UsageReportView.model("deepseek/deepseek-v4.1-flash-1017") == "deepseek/deepseek-v4.1-flash-1017")
}

/// The bars sum each part by day, or by month over the year, a coloured row under its own key and the rest as one
/// grey part. A day is read once, however many parts it has: reading one is slow, and a year has thousands of parts.
@Test func barsSumThePartsByDayOrMonth() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = try #require(TimeZone(identifier: "UTC"))
    let format = DateFormatter()
    format.calendar = cal
    format.timeZone = cal.timeZone
    format.dateFormat = "yyyy-MM-dd"
    var read: [String] = []
    let date = { (day: String) in
        read.append(day)
        return format.date(from: day) ?? Date()
    }
    let parts: [(day: String, name: String, cost: Double, tokens: Int)] = [
        ("2026-11-03", "opus", 5, 10), ("2026-11-03", "sonnet", 1, 2), ("2026-11-03", "haiku", 2, 4),
        ("2026-11-20", "opus", 3, 6), ("2026-12-01", "opus", 4, 8)
    ]
    let days = UsageSplit.bars(parts, coloured: ["opus"], byCost: true, months: false, date: date, calendar: cal)
    #expect(
        days.map { "\(format.string(from: $0.date)) \($0.key) \(Int($0.value))" } == [
            "2026-11-03 \(UsageSplit.other) 3", "2026-11-03 opus 5", "2026-11-20 opus 3", "2026-12-01 opus 4"
        ])
    #expect(read == ["2026-11-03", "2026-11-20", "2026-12-01"])
    let months = UsageSplit.bars(parts, coloured: ["opus"], byCost: false, months: true, date: date, calendar: cal)
    #expect(
        months.map { "\(format.string(from: $0.date)) \($0.key) \(Int($0.value))" } == [
            "2026-11-01 \(UsageSplit.other) 6", "2026-11-01 opus 16", "2026-12-01 opus 8"
        ])
}

/// A bar has the pointer from its first second to its last, and the next one from then on: also where summer time
/// makes a day an hour shorter or longer, or takes its midnight.
@Test(arguments: [
    // (zone, by month, the bar's start, its hours)
    ("Europe/Berlin", false, "2026-12-17 00:00", 24.0), ("Europe/Berlin", false, "2026-03-29 00:00", 23.0),
    ("Europe/Berlin", false, "2026-10-25 00:00", 25.0), ("America/Santiago", false, "2026-09-06 01:00", 23.0),
    ("Europe/Berlin", true, "2026-02-01 00:00", 672.0), ("Europe/Berlin", true, "2026-03-01 00:00", 743.0),
    ("Europe/Berlin", true, "2026-10-01 00:00", 745.0)
])
func aBarHasThePointerFromItsStartToItsEnd(zone: String, months: Bool, from: String, hours: Double) throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = try #require(TimeZone(identifier: zone))
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = cal.timeZone
    format.dateFormat = "yyyy-MM-dd HH:mm"
    let start = try #require(format.date(from: from)), end = start + hours * 3600
    for place in [start, start + 1, start + hours * 1800, end - 1] {
        #expect(UsageSplit.bar(at: place, months: months, calendar: cal) == start, "\(place)")
    }
    #expect(UsageSplit.bar(at: end, months: months, calendar: cal) == end)
    #expect(UsageSplit.bar(at: start - 1, months: months, calendar: cal) < start)
}

/// A row gets a colour of its own with at least 1 % of the span, the biggest first, as many as there are colours;
/// the rest share the grey part. Its share in the table has one decimal.
@Test func rowsWithAShareOfTheirOwnGetAColour() {
    let rows = [
        UsageSplit.Row(id: "fable", cost: 266, tokens: 1), UsageSplit.Row(id: "opus", cost: 730, tokens: 9),
        UsageSplit.Row(id: "sonnet", cost: 3, tokens: 50), UsageSplit.Row(id: "free", cost: 0, tokens: 40)
    ]
    #expect(UsageSplit.coloured(rows, total: 999, byCost: true, slots: 9) == ["opus", "fable"])
    #expect(UsageSplit.coloured(rows, total: 100, byCost: false, slots: 2) == ["sonnet", "free"])
    #expect(UsageSplit.coloured(rows, total: 2000, byCost: true, slots: 9) == ["opus", "fable"])
    #expect(UsageSplit.coloured(rows, total: 100_000, byCost: true, slots: 9) == [])   // the span's, not the rows' own
    #expect(UsageSplit.coloured([], total: 0, byCost: true, slots: 9).isEmpty)
    #expect(UsageSplit.share(730, of: 1000) == "73.0%" && UsageSplit.share(0.5, of: 1000) == "<0.1%")
}

/// A day's bars add up to all it used: what the listed chats don't hold stacks as the grey part.
@Test func whatTheListedPartsLeaveIsTheRest() {
    let parts: [(day: String, name: String, cost: Double, tokens: Int)] = [("d1", "a", 3, 30), ("d2", "b", 5, 50)]
    let totals: [(day: String, cost: Double, tokens: Int)] = [("d1", 4, 40), ("d1", 6, 60), ("d2", 5, 50), ("d3", 1, 9)]
    let all = UsageSplit.withRest(parts, totals: totals)
    #expect(
        all.map { "\($0.day) \($0.name) \(Int($0.cost)) \($0.tokens)" } == [
            "d1 a 3 30", "d2 b 5 50", "d1 \(UsageSplit.other) 7 70", "d3 \(UsageSplit.other) 1 9"
        ])
}

/// The chart's week lines: every seven days from when the plan week began, before it and after, within the span.
@Test func weekLinesRepeatFromThePlanWeeksStart() {
    let day = 86400.0, start = Date(timeIntervalSince1970: 1_800_000_000)
    let marks = UsageSplit.weekMarks(start, in: (start - 10 * day)...(start + 15 * day))
    #expect(marks == [start - 7 * day, start, start + 7 * day, start + 14 * day])
}

@Test func usageComparesTheSpanWithTheOneBefore() {
    #expect(UsageReportView.change(12073, before: 5058, days: 30) == "+139% on the 30 days before")
    #expect(UsageReportView.change(50, before: 100, days: 7) == "-50% on the 7 days before")
    #expect(UsageReportView.change(5, before: 0, days: 7) == "nothing the 7 days before")
    #expect(UsageReportView.change(5, before: nil, days: 365) == nil)
    #expect(CostSplit.share(0.5, of: 100) == "<1%" && CostSplit.share(57, of: 100) == "57%")
}

/// The parts of a cost fill their bar however small the cost: under a dollar, they filled as many hundredths of it as
/// there were cents, with the rest hatched as if it were free.
@MainActor @Test(arguments: [0.04, 0.6, 1, 250])
func aCostsPartsFillTheirBar(total: Double) throws {
    let bar = NSHostingView(
        rootView: PartsBar(
            [.init(id: "a", value: total * 0.9, color: .red), .init(id: "b", value: total * 0.1, color: .red)],
            total: total
        ).frame(width: 200))
    bar.frame = NSRect(x: 0, y: 0, width: 200, height: PartsBar.height)
    bar.layoutSubtreeIfNeeded()
    let picture = try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
    bar.cacheDisplay(in: bar.bounds, to: picture)
    let red = (0..<picture.pixelsWide).filter {
        picture.colorAt(x: $0, y: picture.pixelsHigh / 2).map { $0.redComponent > 0.6 && $0.greenComponent < 0.5 }
            ?? false
    }
    #expect(Double(red.count) / Double(picture.pixelsWide) > 0.95)
}

/// A limit says when it runs out at its pace: used up, full before it resets, or where it ends at the reset.
@MainActor @Test func planOutlookSaysWhenALimitRunsOut() {
    let now = Date(timeIntervalSince1970: 1_800_000_000), week: TimeInterval = 7 * 86400
    var forecast = LimitForecast()
    forecast.record(
        UsageGet.Result(
            claude: [], codex: [],
            plans: [
                "grok": [UsageGet.Limit(kind: "week", percent: 47, resets: "in 1d 8h")],
                "claude": [UsageGet.Limit(kind: "week", percent: 84, resets: "in 3d 18h")]
            ],
            plansReadAt: ["grok": now.timeIntervalSince1970, "claude": now.timeIntervalSince1970]), now: now)
    // 47 % with 136 of the week's 168 hours gone ends near 58 % at the reset 32 hours on.
    let grok = UsageView.Line(
        label: "Week", used: 0.47, resets: "Sat", resetAt: now.addingTimeInterval(32 * 3600), window: week, kind: "week"
    )
    let atReset: Double = 47 + 47.0 / 136 * 32
    #expect(PlanOutlook.of(grok, agent: "grok", stale: false, forecast: forecast, now: now) == .atReset(atReset))
    // 84 % in 78 hours fills about 15 hours on, days before the reset.
    let claude = UsageView.Line(
        label: "Week", used: 0.84, resets: "Tue", resetAt: now.addingTimeInterval(90 * 3600), window: week, kind: "week"
    )
    guard
        case .fullBefore(let full) = PlanOutlook.of(claude, agent: "claude", stale: false, forecast: forecast, now: now)
    else {
        Issue.record("not full before its reset")
        return
    }
    #expect(abs(full.timeIntervalSince(now) - 16 / (84.0 / 78) * 3600) < 60)
    var usedUp = claude
    usedUp.used = 1
    #expect(
        PlanOutlook.of(usedUp, agent: "claude", stale: false, forecast: forecast, now: now)
            == .usedUp(back: claude.resetAt))
    #expect(PlanOutlook.of(claude, agent: "claude", stale: true, forecast: forecast, now: now) == .unknown)
}

/// A table under the chart is the page's choice: a row someone picks narrows the page to it, a filter cleared
/// elsewhere leaves no row picked, and a click on a header asks the page for that order. The plans' key keeps its own
/// order, and its column for the pointed moment shows only while there is one, under that moment's name.
@MainActor @Test func theUsageTablesChosenRowIsThePages() {
    final class Page {
        var chosen: String?
        var order = UsageReportView.AgentOrder(by: .cost, ascending: false)
    }
    let page = Page()
    func table(_ stamp: String, hidden: Set<UsageGroupTable.Column> = [], sorts: Bool = true) -> UsageGroupTable {
        UsageGroupTable(
            ids: ["claude", "grok", "codex"], cells: [:], stamp: stamp, nameTitle: "Agent", autosave: "UsageTest",
            selected: Binding(get: { page.chosen }, set: { page.chosen = $0 }),
            order: Binding(get: { page.order }, set: { page.order = $0 }),
            columns: [.name, .pointed, .cost], titles: [.pointed: "Sun 20, 9 AM"], hidden: hidden, sorts: sorts)
    }
    let rows = UsageGroupTable.Coordinator()
    _ = rows.make(table("a", hidden: [.pointed]))
    rows.list.selectRowIndexes([1], byExtendingSelection: false)
    #expect(page.chosen == "grok")
    page.chosen = nil   // Show All
    rows.show(table("a", hidden: [.pointed]))
    #expect(rows.list.selectedRow == -1)
    rows.list.sortDescriptors = [NSSortDescriptor(key: "agent", ascending: true)]
    #expect(page.order == .init(by: .agent, ascending: true))
    let pointed = rows.list.tableColumns[1]
    #expect(pointed.isHidden && pointed.title == "Sun 20, 9 AM")
    rows.show(table("a"))
    #expect(!pointed.isHidden)
    let key = UsageGroupTable.Coordinator()
    _ = key.make(table("a", sorts: false))
    #expect(key.list.tableColumns.allSatisfy { $0.sortDescriptorPrototype == nil })
}

/// A chat's share of its agent's week: its cost since the week began over the agent's, times the week used. An agent
/// without a week limit has none (its column shows money), and a chat idle this week shows a dash.
@Test(arguments: [
    // weekCost, agent's total, week used, share, text
    (3.0, 12.0, 0.4, 0.1, "≈ 10%"),
    (0.01, 100.0, 0.5, 0.00005, "<1%"),
    (0.0, 12.0, 0.4, 0.0, "—")
])
func aChatsShareOfTheWeek(row: (Double, Double, Double, Double, String)) {
    let chat = UsageAgents.Chat(
        id: "c", agent: "claude", title: "t", project: "p", session: nil, cost: 9, tokens: 1, weekCost: row.0)
    let share = UsageReportView.weekShare(
        chat, weekCosts: [.init(name: "claude", cost: row.1, tokens: 1)], used: ["claude": row.2])
    #expect(share.map { abs($0 - row.3) < 1e-9 } == true)
    #expect(UsageReportView.weekText(chat, share: share) == row.4)
}

@Test func aChatWithoutAWeekLimitHasNoShare() {
    let chat = UsageAgents.Chat(
        id: "c", agent: "grok", title: nil, project: "p", session: nil, cost: 9, tokens: 1, weekCost: nil)
    #expect(UsageReportView.weekShare(chat, weekCosts: nil, used: ["claude": 0.4]) == nil)
    #expect(UsageReportView.weekText(chat, share: nil) == nil)
}

/// The rows sort by what the header names, equal ones keeping the order they came in; the chats by their week share,
/// a chat with none after those with one, then by cost.
@Test func rowsSortByTheirColumn() {
    let rows = [
        UsageSplit.Row(id: "b", cost: 5, tokens: 1), UsageSplit.Row(id: "a", cost: 5, tokens: 1),
        UsageSplit.Row(id: "c", cost: 9, tokens: 3)
    ]
    let names = ["a": "Zed", "b": "Amp", "c": "Kilo"]
    func ids(_ by: UsageReportView.AgentSort, up: Bool, shares: [String: Double?] = [:]) -> [String] {
        UsageReportView.sorted(rows, by: .init(by: by, ascending: up), names: { names[$0] ?? $0 }, shares: shares)
            .map(\.id)
    }
    #expect(ids(.cost, up: false) == ["c", "b", "a"] && ids(.cost, up: true) == ["b", "a", "c"])
    #expect(ids(.agent, up: true) == ["b", "c", "a"] && ids(.tokens, up: false).first == "c")
    #expect(ids(.week, up: false, shares: ["a": 0.02, "b": 0.09, "c": nil]) == ["b", "a", "c"])
}
