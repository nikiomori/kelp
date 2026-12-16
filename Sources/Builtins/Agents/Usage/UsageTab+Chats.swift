import Core
import DesignKit
import KelpKit
import SwiftUI

// The Usage tab's chats: where the span went by conversation, and how much of its agent's plan week each one took.
extension UsageReportView {
    /// When each agent's plan week began, from its week limit (its reset less its length), by agent id.
    var weeks: [String: Double] {
        Dictionary(
            UsageView.rows(app).compactMap { row in
                Self.week(row).flatMap { line in
                    line.resetAt.flatMap { reset in
                        line.window.map { (row.id, reset.addingTimeInterval(-$0).timeIntervalSince1970) }
                    }
                }
            }, uniquingKeysWith: { a, _ in a })
    }

    /// An agent's week limit: the one plain "week", not a model's own week.
    static func week(_ row: UsageView.Row) -> UsageView.Line? { row.lines.first { $0.kind == "week" } }

    /// Each listed chat's share of its agent's week (`weekShare`), by chat id: nil for an agent without a week limit.
    func chatShares(_ usage: UsageAgents.Result) -> [String: Double?] {
        let used = Dictionary(
            UsageView.rows(app).compactMap { row in Self.week(row).map { (row.id, $0.used) } },
            uniquingKeysWith: { a, _ in a })
        return Dictionary(
            (usage.chats ?? []).map { ($0.id, Self.weekShare($0, weekCosts: usage.weekCosts, used: used)) },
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
