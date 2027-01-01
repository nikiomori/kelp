// The usage report's history: the summary over the span, and what the split's rows are called.
import AppKit
import Charts
import Core
import CoreUsage
import DesignKit
import KelpKit
import SwiftUI

extension UsageReportView {
    /// A row's name as the table and the chart's card show it.
    func name(_ id: String) -> String {
        if id == UsageSplit.other { return String(localized: "Other") }
        switch split {
        case .agent: return app.catalog.name(id)
        case .model: return Self.model(id)
        case .project: return id
        case .chat:
            let chat = usage?.chats?.first { $0.id == id }
            return chat?.session.flatMap(app.session).map(app.catalog.displayName) ?? chat?.title
                ?? String(localized: "Untitled conversation")
        }
    }

    // MARK: The summary

    /// The headline figures: the span's cost against the span before it, the cost per active day, the tokens, and what
    /// kind of token the cost went on.
    func kpis(_ usage: UsageAgents.Result) -> some View {
        let shown = usage.agents.filter { $0.tokens > 0 }
        let cost = shown.reduce(0) { $0 + $1.cost }, tokens = shown.reduce(0) { $0 + $1.tokens }
        let cached = shown.reduce(0) { $0 + $1.cacheRead }
        let active = Set(usage.days.filter { $0.tokens > 0 }.map(\.day)).count
        let before = usage.previous.map { $0.reduce(0) { $0 + $1.cost } }
        let costs = shown.compactMap(\.costs)
        // The figures stand on one plate with a rule between neighbours, because together they answer one question.
        return HStack(alignment: .top, spacing: 0) {
            stat(
                money(cost, tokens), String(localized: "at API prices"), Self.change(cost, before: before, days: range))
            Divider()
            stat(
                money(cost / Double(max(1, active)), 0), String(localized: "per active day"),
                String(localized: "\(active) of \(range) days"))
            Divider()
            stat(
                count(tokens), String(localized: "tokens"),
                String(localized: "\(percent(cached, of: tokens)) from cache"))
            if let first = costs.first {
                Divider()
                CostSplit(costs: costs.dropFirst().reduce(first) { $0.plus($1) }).padding(Metrics.inset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)   // across the page, as the chart under it
        .groupCard()
    }

    /// One of the plate's figures: a number over what it counts, inset from the plate's edge and the rules.
    private func stat(_ value: String, _ label: String, _ more: String?) -> some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            Text(value).font(.ui(TextSize.title, weight: .semibold).monospacedDigit())
            Group {
                Text(label)
                if let more { Text(more) }
            }
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        .padding(Metrics.inset)
    }

    /// Returns the line under the cost that compares it with the span before, such as "+139% on the 30 days before",
    /// or nil when the span before wasn't read.
    nonisolated static func change(_ cost: Double, before: Double?, days: Int) -> String? {
        guard let before, cost > 0 || before > 0 else { return nil }
        guard before > 0 else { return String(localized: "nothing the \(days) days before") }
        let change = Int(((cost / before - 1) * 100).rounded())
        return String(localized: "\(change > 0 ? "+" : "")\(change)% on the \(days) days before")
    }
}

/// Shows what kind of token the cost went on. Reading the cache is most of a long chat's bill, and writing the cache
/// is much of the rest.
struct CostSplit: View {
    private static let costNarrowest: CGFloat = 240   // where the cost goes, and its key
    let costs: UsageAgents.Costs

    var body: some View {
        let parts = Self.parts(costs), total = parts.reduce(0) { $0 + $1.cost }
        VStack(alignment: .leading, spacing: 6) {
            Text("Where the cost goes").foregroundStyle(.secondary)
            PartsBar(parts.map { PartsBar.Part(id: $0.name, value: $0.cost, color: $0.color) }, total: total)
            // The parts sit two to a row, because four in a row were cut short at the figures' width.
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                ForEach(Array(stride(from: 0, to: parts.count, by: 2)), id: \.self) { start in
                    GridRow {
                        ForEach(parts[start..<min(start + 2, parts.count)], id: \.name) { part in
                            HStack(spacing: 4) {
                                PartsBar.Swatch(part.color)
                                Text("\(part.name) \(Self.share(part.cost, of: total))").fixedSize()
                            }
                        }
                    }
                }
            }
            .foregroundStyle(.secondary)
        }
        .font(.ui(TextSize.caption))
        .frame(minWidth: Self.costNarrowest, maxWidth: .infinity, alignment: .leading)
    }

    static func parts(_ costs: UsageAgents.Costs) -> [(name: String, cost: Double, color: Color)] {
        [
            (String(localized: "Cache reads"), costs.cacheRead, .blue),
            (String(localized: "Cache writes"), costs.cacheWrite, .cyan),
            (String(localized: "Output"), costs.output, .purple), (String(localized: "Input"), costs.input, .gray)
        ]
        .filter { $0.cost > 0 }
    }

    nonisolated static func share(_ part: Double, of total: Double) -> String {
        guard total > 0 else { return "0%" }
        let share = part / total
        return share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%"
    }
}
