import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import BuiltinAgents

@MainActor @Test func usageNamesClaudeModelsAsClaudeCodeDoes() {
    #expect(UsageReportView.model("claude-opus-5-5") == "Opus 5.5")
    #expect(UsageReportView.model("claude-haiku-4-5-20251001") == "Haiku 4.5")
    #expect(UsageReportView.model("claude-opus-5") == "Opus 5")
    #expect(UsageReportView.model("deepseek/deepseek-v4.1-flash-1017") == "deepseek/deepseek-v4.1-flash-1017")
}

@Test func monthsSumTheirDaysAndEndWithThisOne() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = try #require(TimeZone(identifier: "UTC"))
    let day = { (y: Int, m: Int, d: Int) in try #require(cal.date(from: DateComponents(year: y, month: m, day: d))) }
    let days = [
        try day(2026, 10, 5): 10.0, try day(2026, 10, 20): 5, try day(2026, 11, 1): 3, try day(2025, 11, 10): 99
    ]
    let months = MonthBars.months(days, now: try day(2026, 11, 13), calendar: cal)
    let december = try day(2025, 12, 1)
    #expect(months.count == 12 && months.first?.start == december)
    #expect(months.last?.value == 3 && months[10].value == 15 && !months.contains { $0.value == 99 })   // a year ago is out
}

@Test func usageComparesTheSpanWithTheOneBefore() {
    #expect(
        UsageReportView.change(12073, before: 5058, days: 30) == "at API prices · +139% on the 30 days before ($5,058)")
    #expect(UsageReportView.change(50, before: 100, days: 7) == "at API prices · -50% on the 7 days before ($100)")
    #expect(UsageReportView.change(5, before: 0, days: 7) == "at API prices · nothing the 7 days before")
    #expect(UsageReportView.change(5, before: nil, days: 371) == "at API prices")
    #expect(CostSplit.share(0.5, of: 100) == "<1%" && CostSplit.share(57, of: 100) == "57%")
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
    #expect(PlanOutlook.usedUp(back: nil).text(usedUp, now: now) == "Used up")
}

/// The agents' table is the page's choice of agent: a row someone picks narrows the page to it, a filter cleared
/// elsewhere leaves no row picked, a row that narrows nothing can't be picked, and a click on a header asks the page
/// for that order. The lines sort by what the header names, and equal ones keep the order they came in.
@MainActor @Test func theUsageTablesChosenRowIsThePagesAgent() {
    final class Page {
        var chosen: String?
        var order = UsageReportView.AgentOrder(by: .cost, ascending: false)
    }
    let page = Page()
    func table(_ stamp: String) -> UsageAgentTable {
        UsageAgentTable(
            items: [.init(id: "claude"), .init(id: "grok"), .init(id: "idle", picks: false)], cells: [:], stamp: stamp,
            spanTitle: "Last 30 days", selected: Binding(get: { page.chosen }, set: { page.chosen = $0 }),
            order: Binding(get: { page.order }, set: { page.order = $0 }))
    }
    let rows = UsageAgentTable.Coordinator()
    _ = rows.make(table("a"))
    rows.outline.selectRowIndexes([1], byExtendingSelection: false)
    #expect(page.chosen == "grok")
    page.chosen = nil   // Show All
    rows.show(table("a"))
    #expect(rows.outline.selectedRow == -1)
    #expect(!rows.outlineView(rows.outline, shouldSelectItem: rows.outline.item(atRow: 2) as Any))
    rows.outline.sortDescriptors = [NSSortDescriptor(key: "agent", ascending: true)]
    #expect(page.order == .init(by: .agent, ascending: true))

    func line(_ id: String, _ cost: Double?, _ tokens: Int = 1) -> UsageReportView.Line {
        .init(
            id: id,
            usage: cost.map {
                .init(
                    id: id, cost: $0, tokens: tokens, input: 0, output: 0, cacheWrite: 0, cacheRead: 0, models: [],
                    projects: [])
            })
    }
    let lines = [line("b", 5), line("a", 5), line("c", 9, 3), line("idle", nil)]
    func ids(_ by: UsageReportView.AgentSort, up: Bool) -> [String] {
        UsageReportView.sorted(lines, by: .init(by: by, ascending: up), names: ["a": "Zed", "b": "Amp"]).map(\.id)
    }
    #expect(ids(.cost, up: false) == ["c", "b", "a", "idle"] && ids(.cost, up: true) == ["idle", "b", "a", "c"])
    #expect(ids(.agent, up: true) == ["b", "c", "idle", "a"] && ids(.tokens, up: false).first == "c")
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

/// Chats sort by their week share, a chat with none after those with one, then by cost; or by tokens.
@Test func chatsSortByTheirWeek() {
    func chat(_ id: String, cost: Double, tokens: Int) -> UsageAgents.Chat {
        .init(id: id, agent: "claude", title: id, project: "p", session: nil, cost: cost, tokens: tokens, weekCost: 1)
    }
    let chats = [chat("a", cost: 5, tokens: 1), chat("b", cost: 1, tokens: 9), chat("c", cost: 9, tokens: 5)]
    let shares: [String: Double?] = ["a": 0.02, "b": 0.09, "c": nil]
    let byWeek = UsageReportView.sorted(chats, by: .init(by: .week, ascending: false), shares: shares)
    #expect(byWeek.map(\.id) == ["b", "a", "c"])
    let byTokens = UsageReportView.sorted(chats, by: .init(by: .tokens, ascending: false), shares: shares)
    #expect(byTokens.map(\.id) == ["b", "c", "a"])
}
