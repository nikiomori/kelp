import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

// The Usage tab's one table under the chart: the split's rows, in the chart's colours.
extension UsageReportView {
    /// The split's rows as the system's table (`UsageGroupTable`), eight and the rest on request. A row under the
    /// pointer lights its part of the bars. A click on an agent, a model or a project narrows the page to it, and a
    /// click on it again goes back to all; a click on a chat Kelp has opens it.
    func table(_ usage: UsageAgents.Result) -> some View {
        let total = spanTotal(usage)
        let weeks = split == .chat ? chatShares(usage) : [:]
        let order = Binding {
            orders[split] ?? .init(by: .cost, ascending: false)
        } set: {
            orders[split] = $0
        }
        let shown = shown(usage)
        let cells = Dictionary(shown.map { ($0.id, cells($0, usage, total: total, week: weeks[$0.id] ?? nil)) }) {
            a, _ in
            a
        }
        let figures = shown.map { "\($0.id):\($0.cost):\($0.tokens):\(weeks[$0.id].map { "\($0 ?? -1)" } ?? "")" }
        return UsageGroupTable(
            ids: shown.map(\.id), cells: cells,
            stamp: "\(split) \(range) \(byCost) \(colouredIds) \(figures.joined(separator: ","))",
            nameTitle: Self.nameTitle(split), autosave: Self.autosave(split), selected: chosen(usage), order: order,
            columns: Self.columns(split), hovered: $lit)
    }

    /// The rows the table lists, in its order: eight, or all of them after Show All.
    func shown(_ usage: UsageAgents.Result) -> [UsageSplit.Row] {
        let order = orders[split] ?? .init(by: .cost, ascending: false)
        let weeks = split == .chat ? chatShares(usage) : [:]
        let sorted = Self.sorted(rows(usage), by: order, names: name, shares: weeks)
        return showsAll ? sorted : Array(sorted.prefix(Self.listed))
    }

    static func columns(_ split: UsageSplit) -> [UsageGroupTable.Column] {
        switch split {
        case .agent, .project: [.name, .share, .tokens, .cost]
        case .model: [.name, .owner, .share, .tokens, .cost]
        case .chat: [.name, .project, .share, .week, .tokens]
        }
    }
    private static func nameTitle(_ split: UsageSplit) -> String {
        switch split {
        case .agent: String(localized: "Agent")
        case .model: String(localized: "Model")
        case .project: String(localized: "Project")
        case .chat: String(localized: "Chat")
        }
    }
    private static func autosave(_ split: UsageSplit) -> String {
        switch split {
        case .agent: "Usage.agent"
        case .model: "Usage.model"
        case .project: "Usage.project"
        case .chat: "Usage.chat"
        }
    }

    /// What a click on a row does: narrows the page to the agent, model or project, or opens the chat.
    private func chosen(_ usage: UsageAgents.Result) -> Binding<String?> {
        switch split {
        case .agent: $selected
        case .model: $model
        case .project: $project
        case .chat:
            Binding {
                nil
            } set: { id in
                if let session = usage.chats?.first(where: { $0.id == id })?.session {
                    app.workbench.focus(session: session)
                }
            }
        }
    }

    /// A row's cells in its split's columns.
    private func cells(_ row: UsageSplit.Row, _ usage: UsageAgents.Result, total: Double, week: Double?) -> [AnyView] {
        let value = byCost ? row.cost : Double(row.tokens)
        let name = HStack(spacing: Metrics.gap) {
            Circle().fill(color(row.id)).frame(width: Metrics.legendDot, height: Metrics.legendDot)
            Text(self.name(row.id)).lineLimit(1).truncationMode(split == .project ? .middle : .tail)
        }
        let share: AnyView =
            byCost && row.cost == 0
            ? AnyView(Text("no list price").font(.ui(TextSize.caption)).foregroundStyle(.secondary))
            : AnyView(
                HStack(spacing: Metrics.gapWide) {
                    MeterBar(share: total > 0 ? value / total : 0, tint: color(row.id))
                    Text(UsageSplit.share(value, of: total)).font(.ui(TextSize.caption)).monospacedDigit()
                })
        let tokens = Text(count(row.tokens)).foregroundStyle(.secondary).monospacedDigit()
        switch split {
        case .agent, .project:
            return [cell(name), cell(share), cell(tokens, trailing: true), cell(costText(row), trailing: true)]
        case .model:
            let owner = usage.agents.first { $0.models.contains { $0.name == row.id } }.map { app.catalog.name($0.id) }
            return [
                cell(name), cell(Text(owner ?? "").foregroundStyle(.secondary).lineLimit(1)), cell(share),
                cell(tokens, trailing: true), cell(costText(row), trailing: true)
            ]
        case .chat:
            let chat = usage.chats?.first { $0.id == row.id }
            let weekText = chat.flatMap { Self.weekText($0, share: week) } ?? money(row.cost, row.tokens)
            return [
                cell(name), cell(Text(chat?.project ?? "").foregroundStyle(.secondary).lineLimit(1)), cell(share),
                cell(Text(weekText).monospacedDigit(), trailing: true), cell(tokens, trailing: true)
            ]
        }
    }

    /// A row's cost on one line: which agents price their own tokens the footnote's help says.
    private func costText(_ row: UsageSplit.Row) -> some View { Text(money(row.cost, row.tokens)).monospacedDigit() }

    /// A cell's view at its column's edge, in a row's text: a name, a count or a cost has no size of its own, and the
    /// captions keep theirs.
    func cell(_ view: some View, trailing: Bool = false) -> AnyView {
        AnyView(
            view.font(.ui(TextSize.row)).frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading))
    }

    /// The rows by the column the table's header names; equal ones keep the order they came in (the most expensive
    /// first). The week sorts by a chat's share of its week, a chat without one after those with one, then by cost.
    nonisolated static func sorted(
        _ rows: [UsageSplit.Row], by order: AgentOrder, names: (String) -> String, shares: [String: Double?]
    ) -> [UsageSplit.Row] {
        func before(_ first: UsageSplit.Row, _ second: UsageSplit.Row) -> Bool {
            switch order.by {
            case .agent: names(first.id).localizedStandardCompare(names(second.id)) == .orderedAscending
            case .tokens: first.tokens < second.tokens
            case .cost: first.cost < second.cost
            case .week:
                ((shares[first.id] ?? nil) ?? -1, first.cost) < ((shares[second.id] ?? nil) ?? -1, second.cost)
            }
        }
        return rows.sorted { order.ascending ? before($0, $1) : before($1, $0) }
    }
}
