import Core
import CoreUsage
import DesignKit
import KelpKit
import SwiftUI

// The Usage tab's chats: where the span went by conversation, and how much of its agent's plan week each one took.
extension UsageReportView {
    /// When each agent's plan week began, from its week limit (its reset less its length), by agent id.
    static func weeks(_ plans: [UsageView.Row]) -> [String: Double] {
        Dictionary(
            plans.compactMap { row in
                week(row).flatMap { line in
                    line.resetAt.flatMap { reset in
                        line.window.map { (row.id, reset.addingTimeInterval(-$0).timeIntervalSince1970) }
                    }
                }
            }, uniquingKeysWith: { a, _ in a })
    }

    /// When the plan week of the agent the page is about began (the chosen agent's, else Claude's, else the first
    /// with one), for the chart's week lines.
    func weekStart(_ plans: [UsageView.Row]) -> Date? {
        let weeks = Self.weeks(plans)
        return (selected.flatMap { weeks[$0] } ?? weeks[Session.claudeAgent] ?? weeks.values.min())
            .map { Date(timeIntervalSince1970: $0) }
    }

    /// An agent's week limit: the one plain "week", not a model's own week.
    static func week(_ row: UsageView.Row) -> UsageView.Line? { row.lines.first { $0.kind == "week" } }

    /// Each listed chat's share of its agent's week (`weekShare`), by chat id: nil for an agent without a week limit.
    static func chatShares(_ usage: UsageAgents.Result, _ plans: [UsageView.Row]) -> [String: Double?] {
        let used = Dictionary(
            plans.compactMap { row in week(row).map { (row.id, $0.used) } }, uniquingKeysWith: { a, _ in a })
        return Dictionary(
            (usage.chats ?? []).map { ($0.id, weekShare($0, weekCosts: usage.weekCosts, used: used)) },
            uniquingKeysWith: { a, _ in a })
    }

    /// A chat's share of its agent's week: what it cost since the week began, over what all of the agent's work cost
    /// since then, times the share of the week used. Nil when its agent has no week limit to measure by.
    nonisolated static func weekShare(
        _ chat: UsageAgents.Chat, weekCosts: [UsageAgents.Group]?, used: [String: Double]
    ) -> Double? {
        guard let mine = chat.weekCost, let used = used[chat.agent],
            let total = weekCosts?.first(where: { $0.name == chat.agent })?.cost
        else { return nil }
        return total > 0 ? mine / total * used : 0
    }

    /// The text in the week column: "≈ 9%", "<1%", "—" for a chat that used nothing this week, or nil for an agent
    /// without a week limit, which shows the span's cost instead (an API key bills money, not a share).
    nonisolated static func weekText(_ chat: UsageAgents.Chat, share: Double?) -> String? {
        guard let share else { return nil }
        if chat.weekCost == 0 { return "—" }
        return share < 0.005 ? "<1%" : "≈ " + UsageView.percent(share)
    }
}
