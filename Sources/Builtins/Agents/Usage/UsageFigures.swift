import Core
import CoreUsage
import SwiftUI

/// What the History shows of one read for what is chosen on the page: the split's rows with their names and colours,
/// and the chart's bars. The page works it out once as it draws and hands it down, because the chart and the table ask
/// for a name and a colour for every bar and cell.
@MainActor struct UsageFigures {
    /// The split's rows over the span: the agents, models, projects or chats that used anything, the most expensive
    /// first.
    let rows: [UsageSplit.Row]
    /// The rows the table lists, in its order: eight, or all of them after Show All.
    let shown: [UsageSplit.Row]
    /// Each chat's share of its agent's week, by chat id (`UsageReportView.chatShares`): empty for the other splits.
    let shares: [String: Double?]
    /// All the span used, in what the chart shows: what each row's share is of (the chats listed are only some).
    let total: Double
    /// The rows that have a colour of their own, the biggest first.
    let coloured: [String]
    /// The chart's bars: the split's parts by day (or month), a coloured row's own and the rest as one grey part.
    let bars: [UsageSplit.Bar]
    /// The bars' parts as they stack: the coloured rows first, in their order, then the grey part.
    let keys: [String]
    /// What the span used by day (or month), on average.
    let average: Double
    private let names: [String: String]

    init(
        _ usage: UsageAgents.Result, split: UsageSplit, order: UsageReportView.AgentOrder, byCost: Bool, months: Bool,
        days: Int, showsAll: Bool, shares: [String: Double?], name: (String) -> String
    ) {
        let groups: [(String, Double, Int)] =
            switch split {
            case .agent: usage.agents.map { ($0.id, $0.cost, $0.tokens) }
            case .model: usage.models.map { ($0.name, $0.cost, $0.tokens) }
            case .project: usage.projects.map { ($0.name, $0.cost, $0.tokens) }
            case .chat: (usage.chats ?? []).map { ($0.id, $0.cost, $0.tokens) }
            }
        let rows = groups.filter { $0.2 > 0 }.map { UsageSplit.Row(id: $0.0, cost: $0.1, tokens: $0.2) }
        let names = Dictionary(
            (rows.map(\.id) + [UsageSplit.other]).map { ($0, name($0)) }, uniquingKeysWith: { a, _ in a })
        let sorted = UsageReportView.sorted(rows, by: order, names: { names[$0] ?? $0 }, shares: shares)
        let shown = showsAll ? sorted : Array(sorted.prefix(UsageReportView.listed))
        let total = usage.agents.reduce(0) { $0 + (byCost ? $1.cost : Double($1.tokens)) }
        let coloured = UsageSplit.coloured(
            shown, total: total, byCost: byCost, slots: UsageReportView.palette.count)

        let parts: [(day: String, name: String, cost: Double, tokens: Int)] =
            switch split {
            case .agent: usage.days.map { ($0.day, $0.agent, $0.cost, $0.tokens) }
            case .model: (usage.parts?.models ?? []).map { ($0.day, $0.name, $0.cost, $0.tokens) }
            case .project: (usage.parts?.projects ?? []).map { ($0.day, $0.name, $0.cost, $0.tokens) }
            case .chat: (usage.parts?.chats ?? []).map { ($0.day, $0.name, $0.cost, $0.tokens) }
            }
        let totals = usage.days.map { (day: $0.day, cost: $0.cost, tokens: $0.tokens) }
        let all = split == .agent ? parts : UsageSplit.withRest(parts, totals: totals)
        let bars = UsageSplit.bars(
            all, coloured: Set(coloured), byCost: byCost, months: months, date: UsageReportView.date)
        let stacked = Set(bars.map(\.key))

        (self.rows, self.shown, self.shares, self.total) = (rows, shown, shares, total)
        (self.coloured, self.bars, self.names) = (coloured, bars, names)
        keys = (coloured + [UsageSplit.other]).filter(stacked.contains)
        average = bars.reduce(0) { $0 + $1.value } / Double(months ? 12 : max(1, days))
    }

    /// A row's name as the table and the chart's card show it.
    func name(_ id: String) -> String { names[id] ?? id }

    /// A row's colour: its place among the coloured rows, or grey.
    func color(_ id: String) -> Color {
        coloured.firstIndex(of: id).map { UsageReportView.palette[$0 % UsageReportView.palette.count] }
            ?? Color(nsColor: .tertiaryLabelColor)
    }
}
