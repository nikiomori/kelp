import Core
import DesignKit
import KelpKit
import SwiftUI

/// The last 7 days by how they are paid for: the dollars the API was paid, day by day and piece of work by piece of
/// work, then each plan in percent of its week. The two are never added up. A click on a row shows the chats it took.
struct OverviewWeek: View {
    static let fold = 6   // the rows shown before the rest fold
    let costs: OverviewCosts, app: AppModel

    /// "24 done · $31.20 this week"
    static func facts(_ costs: OverviewCosts) -> String {
        let done = costs.done(since: costs.days.first.map { UsageReportView.date($0.day) } ?? .distantPast)
        let dollars = costs.days.reduce(0) { $0 + $1.cost }
        return [
            String(localized: "\(done) done"),
            dollars > 0 ? String(localized: "\(OverviewSpent.money(dollars)) this week") : nil
        ].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        ForEach(costs.groups) { group in
            VStack(alignment: .leading, spacing: Metrics.gap) {
                heading(group)
                VStack(alignment: .leading, spacing: 0) {
                    switch group.pay {
                    case .api:
                        DayBars(days: costs.days)
                        Divider().padding(.horizontal, Metrics.inset)
                    case .plan(let agent):
                        let used = PlanWeek.used(app, agent: agent)
                        MeterBar(share: used, tint: MeterBar.tint(used)).padding(Metrics.inset)
                        Divider().padding(.horizontal, Metrics.inset)
                    case .unknown: EmptyView()
                    }
                    CostRows(group: group, app: app).padding(.vertical, Metrics.gapTight)
                }
                .groupCard()
                .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
            }
        }
    }

    private func heading(_ group: OverviewCosts.Group) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            switch group.pay {
            case .api:
                Text("Paid by the API").font(.ui(TextSize.body, weight: .semibold))
                Text(OverviewSpent.money(group.total)).font(.ui(TextSize.title, weight: .semibold).monospacedDigit())
                Spacer(minLength: 0)
                Text(
                    verbatim: ([String(localized: "\(group.rows.count) tasks")] + group.agents.map(app.catalog.name))
                        .joined(separator: " · ")
                )
                .foregroundStyle(.secondary)
            case .plan(let agent):
                Text("\(app.catalog.name(agent)) plan").font(.ui(TextSize.body, weight: .semibold))
                Text(OverviewSpent.percent(PlanWeek.used(app, agent: agent)))
                    .font(.ui(TextSize.title, weight: .semibold).monospacedDigit())
                Spacer(minLength: 0)
                if let words = PlanWeek(app, agent: agent) { Text(words.text).foregroundStyle(words.ink) }
            case .unknown(let agent):
                Text(app.catalog.name(agent)).font(.ui(TextSize.body, weight: .semibold))
                Spacer(minLength: 0)
            }
        }
        .font(.ui(TextSize.caption)).lineLimit(1)
    }
}

/// A column for each of the 7 days, as tall as what the API was paid on it; today's is darker.
private struct DayBars: View {
    private static let height: CGFloat = 44, width: CGFloat = 40
    let days: [UsageTasks.Day]

    var body: some View {
        let top = max(days.map(\.cost).max() ?? 0, 0.01)
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element.day) { index, day in
                let today = index == days.count - 1
                VStack(spacing: Metrics.gapTight) {
                    Text(verbatim: day.cost > 0 ? OverviewSpent.money(day.cost) : " ")
                        .fontWeight(today ? .semibold : .regular)
                    UnevenRoundedRectangle(topLeadingRadius: Metrics.markRadius, topTrailingRadius: Metrics.markRadius)
                        .fill(today ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                        .frame(maxWidth: Self.width).frame(height: max(Metrics.hairline, Self.height * day.cost / top))
                    Text(today ? String(localized: "Today") : Self.name(day.day))
                        .foregroundStyle(today ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            }
        }
        .font(.ui(TextSize.caption).monospacedDigit()).lineLimit(1)
        .padding(Metrics.inset)
    }

    private static func name(_ day: String) -> String {
        UsageReportView.date(day).formatted(.dateTime.weekday(.abbreviated).day())
    }
}

/// A group's work, the dearest first, the rest behind a line that says how much it is.
private struct CostRows: View {
    let group: OverviewCosts.Group, app: AppModel
    @State private var unfolded = false
    @State private var open: Set<String> = []

    var body: some View {
        // One row more than fits is shown rather than folded: the line would take its place.
        let most = group.rows.count == OverviewWeek.fold + 1 ? group.rows.count : OverviewWeek.fold
        let shown = unfolded ? group.rows : Array(group.rows.prefix(most))
        ForEach(shown) { row in
            CostRow(row: row, group: group, app: app, open: open.contains(row.id)) {
                withAnimation(Motion.reduced ? nil : .easeOut(duration: Motion.base)) {
                    if open.remove(row.id) == nil { open.insert(row.id) }
                }
            }
        }
        if shown.count < group.rows.count {
            let rest = group.rows.dropFirst(shown.count)
            Button {
                unfolded = true
            } label: {
                HStack {
                    Text("\(rest.count) more")
                    Spacer(minLength: 0)
                    Text(group.pay.words(rest.reduce(0) { $0 + $1.amount }))
                }
                .font(.ui(TextSize.body).monospacedDigit()).foregroundStyle(.secondary)
                .padding(.leading, CostRow.indent).padding(.trailing, Metrics.inset)
                .frame(minHeight: CostRow.height).contentShape(Rectangle())
            }
            .buttonStyle(PointerButtonStyle(flush: true))
        }
    }
}

private struct CostRow: View {
    static var height: CGFloat { TextSize.of(Metrics.rowSection) }
    static var indent: CGFloat {
        Metrics.inset + TextSize.of(Metrics.mark) * 2 + Metrics.gapWide * 2   // past the chevron and the mark
    }
    private static let bar: CGFloat = 110, amount: CGFloat = 60
    let row: OverviewCosts.Group.Row, group: OverviewCosts.Group, app: AppModel
    let open: Bool
    let toggle: () -> Void
    private var task: OverviewTask { row.task }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Metrics.gapWide) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.symbol(Metrics.iconTiny))
                    .foregroundStyle(.tertiary).frame(width: TextSize.of(Metrics.mark))
                TaskMark(state: task.state)
                Text(task.title).font(.ui(TextSize.body)).layoutPriority(1)
                Text(detail).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                Spacer(minLength: Metrics.gapWide)
                HStack(spacing: Metrics.gapTight) {
                    ForEach(Set(task.chats.map(\.agent)).sorted(), id: \.self) { AgentLogo(app: app, agent: $0) }
                }
                .fixedSize()
                MeterBar(share: row.amount / max(group.rows[0].amount, .leastNonzeroMagnitude), tint: tint)
                    .frame(width: Self.bar)
                Text(group.pay.words(row.amount))
                    .font(.ui(TextSize.body, weight: group.pay == .api ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(group.pay == .api ? .primary : .secondary)
                    .frame(minWidth: TextSize.of(Self.amount), alignment: .trailing).fixedSize()
            }
            .lineLimit(1).padding(.horizontal, Metrics.inset).frame(minHeight: Self.height)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
            .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        if open { ForEach(task.chats) { chat($0) } }
    }

    private var tint: Color { group.pay == .api ? .secondary : Color(nsColor: .tertiaryLabelColor) }

    /// A chat it took, which a click opens.
    private func chat(_ chat: OverviewTask.Chat) -> some View {
        Button {
            if let session = chat.session { app.workbench.focus(session: session) }
        } label: {
            HStack(spacing: Metrics.gapWide) {
                AgentLogo(app: app, agent: chat.agent)
                Text(chat.title).font(.ui(TextSize.row)).layoutPriority(1)
                Text(model(chat)).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                Spacer(minLength: Metrics.gapWide)
                Text(group.pay.words(chat.week)).font(.ui(TextSize.row).monospacedDigit()).foregroundStyle(.secondary)
            }
            .lineLimit(1).padding(.leading, Self.indent).padding(.trailing, Metrics.inset)
            .frame(minHeight: TextSize.of(Metrics.row)).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true)).disabled(chat.session.flatMap(app.session) == nil)
    }

    private func model(_ chat: OverviewTask.Chat) -> String {
        [UsageReportView.model(chat.model), chat.turns > 0 ? String(localized: "\(chat.turns) turns") : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "#126 · today", "#128 · ready to merge", "a commit · Fri", "working", or the day it was last worked on.
    private var detail: String {
        let when = task.waits ?? Self.when(task.doneAt.map(OverviewModel.day) ?? task.last)
        if let pr = task.pr { return "#\(pr.number) · \(when)" }
        return task.doneAt == nil ? when : String(localized: "a commit · \(when)")
    }
    private static func when(_ day: String) -> String {
        day == OverviewModel.day(Date())
            ? String(localized: "today")
            : UsageReportView.date(day).formatted(.dateTime.weekday(.abbreviated))
    }
}
