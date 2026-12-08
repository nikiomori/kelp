import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import BuiltinAgents

// The plan limits in the sidebar's foot line: each agent's name and one share.
private func line(_ kind: String, _ used: Double, resets: String? = nil) -> UsageView.Line {
    UsageView.Line(label: UsageView.label(kind), used: used, resets: resets, window: UsageGet.window(kind), kind: kind)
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

/// The foot says an agent's week, or its fullest limit when it has no weekly one.
@Test(
    arguments: [
        ([("session", 0.99), ("week", 0.42)], 0.42),
        ([("session", 0.3), ("month", 0.7)], 0.7),
        ([("session", 0.16)], 0.16)
    ] as [([(String, Double)], Double)])
func theFootSaysAnAgentsWeek(lines: [(String, Double)], says: Double) {
    let row = UsageView.Row(
        id: "claude", name: "Claude", fullName: "Claude Code", lines: lines.map { line($0.0, $0.1) })
    #expect(UsageView.headline(row) == says)
}

/// The tooltip has every limit, its share and when it resets, under the agent's full name.
@Test func theFootsTooltipHasEveryLimit() {
    let row = UsageView.Row(
        id: "claude", name: "Claude", fullName: "Claude Code",
        lines: [line("session", 0.99, resets: "3:40 PM"), line("week", 0.42)])
    #expect(UsageView.details(row) == "Claude Code\n5 hours 99% · 3:40 PM\nWeek 42%")
}

/// The fullest plan first, so the ones a narrow foot drops are the emptiest.
@Test func theFootListsTheFullestFirst() {
    let rows = [("grok", 0.09), ("claude", 0.72), ("codex", 0.18)].map {
        UsageView.Row(id: $0.0, name: $0.0, fullName: $0.0, lines: [line("week", $0.1)])
    }
    #expect(UsageView.byUse(rows).map(\.id) == ["claude", "codex", "grok"])
}
