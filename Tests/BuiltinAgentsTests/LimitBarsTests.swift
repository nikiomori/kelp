import Core
import CoreUsage
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

private func line(_ kind: String, _ used: Double) -> UsageView.Line {
    UsageView.Line(label: kind, used: used, window: UsageGet.window(kind), kind: kind)
}

@MainActor @Test func eachLengthOfWindowGetsTheBarOfItsFullestLimit() {
    let cases: [(lines: [UsageView.Line], bars: [String])] = [
        // Week before 5 hours in the card, 5 hours first in the foot.
        ([line("week", 0.41), line("session", 0.83)], ["session", "week"]),
        // Claude on Max: two weeks, one bar.
        ([line("week", 0.84), line("week · Fable", 0.65)], ["week"]),
        // Antigravity: a week per model group, the fullest.
        ([line("Gemini week", 0.35), line("Claude week", 0.88), line("GPT week", 0.1)], ["Claude week"]),
        // Kimi: three windows, three bars.
        ([line("month", 0.3), line("session", 0.2), line("week", 0.47)], ["session", "week", "month"]),
        // Cursor's pools have no known window: they count as one long window.
        ([line("month", 0.23), line("Auto", 0.71), line("API", 0.05)], ["Auto"])
    ]
    for (lines, bars) in cases {
        #expect(LimitBars.bars(lines, agent: "a", shown: [], hidden: []).map(\.kind) == bars)
    }
}

@MainActor @Test func theEyeKeepsEveryLimitOfTheAgentAsItStoodAndNewOnesFollowTheDefault() {
    let lines = [line("week", 0.84), line("week · Fable", 0.65)]
    let next = LimitBars.toggled(lines[1], in: lines, agent: "claude", shown: [], hidden: ["codex/week"])
    #expect(next.shown == ["claude/week", "claude/week · Fable"] && next.hidden == ["codex/week"])
    // Fable overtaking the week doesn't take the week's bar away, as it would by the default.
    let later = [line("week", 0.84), line("week · Fable", 0.9), line("session", 0.1)]
    #expect(
        LimitBars.bars(later, agent: "claude", shown: next.shown, hidden: next.hidden).map(\.kind)
            == ["session", "week", "week · Fable"])
    // Hiding the week leaves Fable, and hiding that too leaves the fullest, never no bar.
    let hid = LimitBars.toggled(lines[0], in: lines, agent: "claude", shown: next.shown, hidden: next.hidden)
    #expect(
        LimitBars.bars(lines, agent: "claude", shown: hid.shown, hidden: hid.hidden).map(\.kind) == ["week · Fable"])
    #expect(LimitBars.bars(lines, agent: "claude", shown: [], hidden: hid.shown + hid.hidden).map(\.kind) == ["week"])
}

/// The word beside a row's percent is always the limit's window, whichever model or pool the limit is for; a limit
/// whose window can't be told keeps its own name.
@MainActor
@Test(arguments: [
    ("session", "5h"), ("day", "day"), ("week", "wk"), ("week · Fable", "wk"), ("Gemini week", "wk"), ("month", "mo"),
    ("plan", "mo"), ("Auto", "Auto")
])
func aBarIsNamedByItsWindow(kind: String, tag: String) {
    #expect(LimitBars.tag(kind) == tag)
}

/// Where a bar turns orange: past the time gone, when more than that is used; nowhere when less is.
@Test(
    arguments: [
        (0.64, 0.5, 0.78125), (0.59, 0.73, 1), (0.3, nil, 1), (0.95, 0.5, 0.5 / 0.95), (0.5, 0.5, 1),
        (0.02, 0.01, 0.48 / 3)   // a fill as short as the bar is thick
    ] as [(Double, Double?, Double)])
func aBarTurnsOrangeWhereItRunsAheadOfTheTime(used: Double, pace: Double?, past: Double) {
    #expect(abs(UsageView.Bar.past(used: used, pace: pace, width: 48, height: 3) - past) < 0.0001)
}

/// Agents with nothing used share the foot's last line, saying what they're at; the first cent or request gives one its
/// row again.
@Test(
    arguments: [
        ("opencode", 0, 0, "$0"), ("opencode", 1.4, 0, nil), ("openrouter", 0, 0, "0/50"), ("openrouter", 0, 12, nil),
        ("claude", 0, 59, nil)
    ] as [(String, Double, Int, String?)])
func agentsWithNothingUsedShareALine(id: String, dollars: Double, used: Int, says: String?) {
    var row = UsageView.Row(id: id, name: id, fullName: id)
    switch id {
    case "opencode": row.spend = UsageGet.Spend(month: dollars, today: 0, requests: 441, requestsToday: 0)
    case "openrouter":
        let usage = UsageGet.Result(
            claude: [], codex: [],
            plans: ["openrouter": [.init(kind: "day", percent: Double(used) * 2, resets: nil, requests: used)]])
        row = UsageView.openRouter(usage, credits: false) { $0 }[0]
    default: row.lines = [line("week", Double(used) / 100)]
    }
    #expect(UsageView.idle(row) == (says != nil))
    if let says { #expect(UsageView.nothing(row) == says) }
}

@MainActor @Test func hiddenAgentsLeaveTheFootButNeverAllOfThem() {
    func row(_ id: String, _ used: Double) -> UsageView.Row {
        UsageView.Row(id: id, name: id, fullName: id, lines: [line("week", used)])
    }
    let rows = [row("claude", 0.84), row("grok", 0.62), row("kimi", 0)]
    #expect(UsageView.visible(rows, hidden: ["grok"]).map(\.id) == ["claude"])
    #expect(UsageView.visible(rows, hidden: []).map(\.id) == ["claude", "grok"])   // 0% says nothing
    #expect(UsageView.visible(rows, hidden: ["claude", "grok"]).map(\.id) == ["claude", "grok"])   // the way back stays
}

/// The eye on an agent's last bar in the foot takes the agent out of the foot; any other eye only hides or shows its bar.
@Test func theEyeOnTheLastBarHidesTheAgent() {
    let grok = UsageView.Row(id: "grok", name: "Grok", fullName: "Grok", lines: [line("week", 1)])
    #expect(UsageView.hiding(line("week", 1), of: grok, bars: ["week"], hidden: ["codex"]) == ["codex", "grok"])
    let claude = UsageView.Row(id: "claude", name: "Claude", fullName: "Claude", lines: [line("week", 0.2)])
    #expect(UsageView.hiding(line("week", 0.2), of: claude, bars: ["session", "week"], hidden: []) == nil)
    #expect(UsageView.hiding(line("session", 0.1), of: claude, bars: ["week"], hidden: []) == nil)   // showing one
}

/// The pointer leaves the row for the card to click an eye: the card stays while it is on it, and goes after it leaves.
@MainActor @Test func theLimitCardStaysWhileThePointerIsOnIt() {
    let card = LimitCardHover()
    card.show("claude")
    card.hover("claude", false)   // off the row…
    card.card(true)   // …and onto the card, within the close's wait
    card.pending.flush()   // the close the row's leaving asked for: its wait is over
    #expect(card.shown == "claude")
    card.card(false)
    card.pending.flush()
    #expect(card.shown == nil)
}

/// A row of spend (OpenCode) has no limit to fill: it stays in the foot while the month has a request.
@MainActor @Test func aRowOfSpendStaysWhileTheMonthHasARequest() {
    func spent(_ id: String, _ requests: Int) -> UsageView.Row {
        var row = UsageView.Row(id: id, name: id, fullName: id)
        row.spend = UsageGet.Spend(month: 0, today: 0, requests: requests, requestsToday: 0)
        return row
    }
    let rows = [spent("opencode", 329), UsageView.Row(id: "claude", name: "", fullName: "", lines: [line("week", 0.5)])]
    #expect(UsageView.visible(rows, hidden: []).map(\.id) == ["opencode", "claude"])
    #expect(UsageView.visible([spent("opencode", 0)] + rows.dropFirst(), hidden: []).map(\.id) == ["claude"])
    // OpenRouter's day stays at 0%: "0 of 50" is what's left to use today.
    let freeDay = UsageView.Row(id: "openrouter", name: "", fullName: "", lines: [line("day", 0)])
    #expect(UsageView.visible(rows + [freeDay], hidden: []).map(\.id) == ["opencode", "claude", "openrouter"])
}

/// OpenRouter's free day is a row of its own, named and counted against the day the account allows.
@Test(arguments: [
    (
        false,
        [
            "12 of 50 requests today", "Counted from OpenCode, pi and oh-my-pi on this Mac, from midnight UTC.",
            "1,000 a day once the account has $10 of credits."
        ]
    ),
    (
        true,
        ["12 of 1,000 requests today", "Counted from OpenCode, pi and oh-my-pi on this Mac, from midnight UTC."]
    )
])
func openRoutersFreeDayIsARowOfItsOwn(credits: Bool, notes: [String]) throws {
    let usage = UsageGet.Result(
        claude: [], codex: [], plans: ["openrouter": [.init(kind: "day", percent: 24, resets: "3:00am", requests: 12)]])
    let row = try #require(
        UsageView.openRouter(usage, credits: credits) { $0 == "openrouter" ? "OpenRouter" : $0 }.first)
    #expect(row.name == "OpenRouter" && row.lines.map(\.kind) == ["day"] && row.notes == notes)
    #expect(UsageView.openRouter(UsageGet.Result(claude: [], codex: []), credits: credits) { $0 }.isEmpty)
}

/// The card says which free models took the month's requests: "All on" when no request cost money.
@Test(arguments: [
    ([("OpenCode Zen", 317), ("OpenRouter", 12)], 329, "All on free models: OpenCode Zen 317, OpenRouter 12"),
    ([("OpenRouter", 12)], 40, "On free models: OpenRouter 12"),
    ([], 40, nil)
])
func theSpendCardNamesTheFreeModels(free: [(String, Int)], requests: Int, line: String?) {
    let spend = UsageGet.Spend(
        month: 0, today: 0, requests: requests, requestsToday: 0,
        free: free.map { .init(provider: $0.0, requests: $0.1) })
    #expect(UsageView.Details.free(spend) == line)
}
