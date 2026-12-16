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

    /// The chats of the chosen agent, or all of them.
    func shownChats(_ chats: [UsageAgents.Chat]) -> [UsageAgents.Chat] {
        chats.filter { sel == nil || $0.agent == sel }
    }

    /// The table of chats (`UsageGroupTable` with a project and a week column), eight rows and the rest on request. A
    /// click on a chat Kelp has opens it. `limits` are the agents' plan limits now, for their weeks.
    func chats(_ usage: UsageAgents.Result, limits: [UsageView.Row]) -> some View {
        let rows = shownChats(usage.chats ?? [])
        let used = Dictionary(
            limits.compactMap { row in Self.week(row).map { (row.id, $0.used) } },
            uniquingKeysWith: { a, _ in a })
        let shares = Dictionary(
            rows.map { ($0.id, Self.weekShare($0, weekCosts: usage.weekCosts, used: used)) },
            uniquingKeysWith: { a, _ in a })
        let sorted = Self.sorted(rows, by: chatOrder, shares: shares)
        let shown = allChats ? sorted : Array(sorted.prefix(8))
        let top = rows.map { $0.cost > 0 ? $0.cost : Double($0.tokens) }.max() ?? 1
        let cells = Dictionary(
            shown.map { ($0.id, chatCells($0, top: top, share: shares[$0.id] ?? nil)) }, uniquingKeysWith: { a, _ in a }
        )
        let figures = shown.map { "\($0.id):\($0.cost):\(shares[$0.id].map { "\($0 ?? -1)" } ?? "")" }
        let sessions = Dictionary(
            rows.compactMap { c in c.session.map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Text("By Chat").font(.ui(TextSize.body, weight: .semibold))
                if shares.values.contains(where: { $0 != nil }) {
                    Text("share of each agent’s week, estimated from list prices").font(.ui(TextSize.caption))
                        .foregroundStyle(.secondary)
                }
            }
            UsageGroupTable(
                ids: shown.map(\.id), cells: cells,
                stamp: "\(range) \(sel ?? "") \(top) \(figures.joined(separator: ","))",
                nameTitle: String(localized: "Chat"), autosave: "UsageChats",
                selected: Binding {
                    nil
                } set: { id in
                    if let session = id.flatMap({ sessions[$0] }) { app.workbench.focus(session: session) }
                }, order: $chatOrder, columns: [.name, .project, .share, .week, .tokens])
            if rows.count > 8 {
                Button(allChats ? String(localized: "Show Fewer") : String(localized: "Show All \(rows.count)")) {
                    allChats.toggle()
                }
                .controlSize(.small).font(.ui(TextSize.row))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    /// A chat's cells in the columns' order: its title, its project, its bar, its week and its tokens.
    private func chatCells(_ chat: UsageAgents.Chat, top: Double, share: Double?) -> [AnyView] {
        let title = chat.session.flatMap(app.session).map(app.catalog.displayName) ?? chat.title
        let name = Text(title ?? String(localized: "Untitled conversation"))
            .foregroundStyle(title == nil ? .secondary : .primary).lineLimit(1)
        let bar = MeterBar(
            share: (chat.cost > 0 ? chat.cost : Double(chat.tokens)) / max(top, 1),
            tint: Color(nsColor: .tertiaryLabelColor), height: 3)
        return [
            cell(name), cell(Text(chat.project).foregroundStyle(.secondary).lineLimit(1)), cell(bar),
            cell(
                Text(Self.weekText(chat, share: share) ?? money(chat.cost, chat.tokens)).monospacedDigit(),
                trailing: true),
            cell(Text(count(chat.tokens)).foregroundStyle(.secondary).monospacedDigit(), trailing: true)
        ]
    }

    /// The chats by the column the table's header names; equal ones keep the order they came in (the most expensive
    /// first). The week sorts by the share, then a chat without one by its cost.
    nonisolated static func sorted(
        _ chats: [UsageAgents.Chat], by order: AgentOrder, shares: [String: Double?]
    ) -> [UsageAgents.Chat] {
        func before(_ first: UsageAgents.Chat, _ second: UsageAgents.Chat) -> Bool {
            switch order.by {
            case .agent: (first.title ?? "").localizedStandardCompare(second.title ?? "") == .orderedAscending
            case .tokens: first.tokens < second.tokens
            case .cost: first.cost < second.cost
            case .week:
                ((shares[first.id] ?? nil) ?? -1, first.cost) < ((shares[second.id] ?? nil) ?? -1, second.cost)
            }
        }
        return chats.sorted { order.ascending ? before($0, $1) : before($1, $0) }
    }
}
