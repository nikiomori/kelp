import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Today by project: what got done, what waits to be merged or committed, and what each piece of it has cost so far,
/// earlier days too; then how the week goes for each agent. A click on a line opens its pull request or its chat.
struct OverviewToday: View {
    static let fold = 5   // the finished tasks of a project shown before the rest fold
    let costs: OverviewCosts, model: OverviewModel
    private var app: AppModel { model.app }

    /// "5 done · 1 ready to merge"
    static func facts(_ costs: OverviewCosts, since: Date) -> String {
        [
            String(localized: "\(costs.done(since: since)) done"),
            costs.ready > 0 ? String(localized: "\(costs.ready) ready to merge") : nil
        ].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        ForEach(costs.projects(since: model.today)) { TodayProject(project: $0, model: model) }
        week
    }

    /// The week so far, a row for each agent whose cost is known.
    @ViewBuilder private var week: some View {
        let rows = weekRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                Text("This week").font(.ui(TextSize.body, weight: .semibold))
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider() }
                        WeekRow(row: row, app: app)
                    }
                }
                .groupCard()
            }
        }
    }

    struct Week: Identifiable {
        var agent: String, pay: OverviewPay, amount: Double
        var id: String { "\(agent)|\(pay)" }
    }
    /// Each agent the API was paid for in the last 7 days, the dearest first, then each plan.
    private var weekRows: [Week] {
        costs.groups.flatMap { group -> [Week] in
            switch group.pay {
            case .api:
                Dictionary(grouping: group.rows.flatMap(\.task.chats), by: \.agent)
                    .map { Week(agent: $0, pay: .api, amount: $1.reduce(0) { $0 + $1.week.price }) }
                    .filter { $0.amount > 0 }.sorted { ($0.amount, $1.agent) > ($1.amount, $0.agent) }
            case .plan(let agent): [Week(agent: agent, pay: group.pay, amount: group.total)]
            case .unknown: []
            }
        }
    }
}

/// A project's day: what waits there first, then the last of what got done, the rest behind a line.
private struct TodayProject: View {
    let project: OverviewCosts.Project, model: OverviewModel
    private var app: AppModel { model.app }
    @State private var unfolded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            heading
            if !project.done.isEmpty || !project.open.isEmpty {
                let count = project.done.count, most = FoldLine.shown(count, most: OverviewToday.fold)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(project.open) { TodayLine(task: $0, model: model) }
                    if !project.done.isEmpty, !project.open.isEmpty {
                        Divider().padding(.leading, TodayLine.indent).padding(.vertical, Metrics.gapTight)
                    }
                    ForEach(unfolded ? project.done : Array(project.done.prefix(most))) {
                        TodayLine(task: $0, model: model)
                    }
                    if most < count {
                        FoldLine(rest: unfolded ? 0 : count - most, indent: TodayLine.indent, height: TodayLine.height)
                        {
                            unfolded.toggle()
                        }
                    }
                    if !project.other.isEmpty { OtherLine(tasks: project.other, app: app) }
                }
                .padding(.vertical, Metrics.gapTight)
                .groupCard()
                .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
            }
        }
    }

    private var heading: some View {
        HStack(spacing: Metrics.gap) {
            if let path = app.repo(project.repo)?.path {
                ProjectLogo(path: path, app: app).frame(width: Metrics.tileRow, height: Metrics.tileRow)
                    .accessibilityHidden(true)
            }
            Text(project.name).font(.ui(TextSize.body, weight: .semibold))
            Text(
                project.done.isEmpty
                    ? String(localized: "nothing done yet") : String(localized: "\(project.done.count) done")
            )
            .foregroundStyle(.secondary)
            Spacer(minLength: Metrics.gapWide)
            Text(spent(project.spent)).font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
        }
        .font(.ui(TextSize.body)).lineLimit(1)
    }

    /// "$9.80 today", "13 % of your Codex week · ≈ $98.20", or both.
    private func spent(_ spent: OverviewSpent) -> String {
        let plans = spent.ofWeeks(app.catalog.name, figure: OverviewSpent.percent).map { [$0] } ?? []
        let dollars = spent.dollars > 0 ? [String(localized: "\(OverviewSpent.money(spent.dollars)) today")] : []
        let worth = spent.worth > 0 ? [OverviewSpent.about(spent.worth)] : []
        return (dollars + plans + worth).joined(separator: " · ")
    }
}

/// An agent's week: what the API was paid for it, or how much of its plan is used and whether that lasts.
private struct WeekRow: View {
    let row: OverviewToday.Week, app: AppModel
    var body: some View {
        let plan = PlanWeek(app, agent: row.agent), used = PlanWeek.used(app, agent: row.agent)
        VStack(spacing: Metrics.gap) {
            HStack(spacing: Metrics.gapWide) {
                AgentLogo(app: app, agent: row.agent)
                Text(app.catalog.name(row.agent))
                Spacer(minLength: 0)
                if row.pay == .api {
                    Text("paid by the API").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    Text(OverviewSpent.money(row.amount)).fontWeight(.semibold)
                } else {
                    if let plan { Text(plan.text).font(.ui(TextSize.caption)).foregroundStyle(plan.ink) }
                    Text(OverviewSpent.percent(used)).fontWeight(.semibold)
                }
            }
            if row.pay != .api { MeterBar(share: used, tint: MeterBar.tint(used)) }
        }
        .font(.ui(TextSize.body).monospacedDigit()).lineLimit(1)
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
        .accessibilityElement(children: .combine)
    }
}

/// An agent's logo in a line of text.
struct AgentLogo: View {
    let app: AppModel, agent: String
    var body: some View {
        let side = TextSize.of(Metrics.markMenu)
        if let icon = app.catalog.icon(agent, size: side) {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: side, height: side).accessibilityHidden(true)
        }
    }
}

/// A project's icon in a line of text, which may come after the line does.
private struct ProjectLogo: NSViewRepresentable {
    let path: String, app: AppModel
    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            view.setContentCompressionResistancePriority(.defaultLow, for: axis)
        }
        ProjectIcon.show(path, in: view, app: app, glows: false)
        return view
    }
    func updateNSView(_ view: NSImageView, context: Context) {}
}

/// One piece of work of the day.
private struct TodayLine: View {
    static var indent: CGFloat { Metrics.inset + TextSize.of(Metrics.mark) + Metrics.gapWide }
    static var height: CGFloat { TextSize.of(Metrics.sheetInset + 8) }
    static let amount: CGFloat = 64   // the column of what each cost
    let task: OverviewTask, model: OverviewModel

    var body: some View {
        Button {
            task.open(model.app)
        } label: {
            line(merge: AnyView(MergeButton(task: task, model: model).hidden()))
                .contentShape(Rectangle()).accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        // Over the line rather than in it: a button inside a button never gets its click.
        .overlay {
            if task.state == .ready {
                HStack(spacing: Metrics.gapWide) {
                    Spacer(minLength: 0)
                    MergeButton(task: task, model: model)
                    cost.hidden()
                }
                .padding(.horizontal, Metrics.inset)
            }
        }
    }

    private func line(merge: AnyView) -> some View {
        HStack(spacing: Metrics.gapWide) {
            TaskMark(state: task.state)
            Text(task.title).font(.ui(TextSize.body)).truncationMode(.tail)
            Spacer(minLength: Metrics.gapWide)
            detail.font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary).layoutPriority(1)
            if task.state == .ready { merge }
            cost
        }
        .lineLimit(1).padding(.horizontal, Metrics.inset).frame(minHeight: Self.height)
    }

    private var cost: some View {
        let spent = task.spent(\.all)
        return Text(spent.words ?? "").font(
            .ui(TextSize.body, weight: spent.dollars > 0 ? .semibold : .regular)
                .monospacedDigit()
        )
        .foregroundStyle(spent.dollars > 0 ? .primary : .secondary)
        .frame(minWidth: TextSize.of(Self.amount), alignment: .trailing).fixedSize()
        .help(spent.ofWeeks(model.app.catalog.name) ?? "")
    }

    /// "#124 · 9:40", "a commit · 10:20", "#128 · ready, 6 of 6 checks" or "not committed · +36 −12".
    private var detail: Text {
        let time = task.doneAt.map { $0.formatted(date: .omitted, time: .shortened) }
        if let pr = task.pr {
            let checks = pr.checks.passed + pr.checks.failed + pr.checks.pending
            let words =
                time
                ?? (task.state == .ready && checks > 0
                    ? String(localized: "ready, \(pr.checks.passed) of \(checks) checks") : task.waits ?? "")
            return Text(verbatim: "#\(pr.number) · \(words)")
        }
        if let time { return Text("a commit · \(time)") }
        guard let left = task.uncommitted else { return Text(verbatim: task.waits ?? "") }
        return Text("not committed") + Text(verbatim: " · ")
            + Text(verbatim: "+\(left.added)").foregroundStyle(Color.textGreen)
            + Text(verbatim: " −\(left.removed)").foregroundStyle(Color.textRed)
    }
}

/// What the day's work outside pull requests took: chats on the main branch, reviews, questions.
private struct OtherLine: View {
    let tasks: [OverviewTask], app: AppModel
    var body: some View {
        let spent = tasks.reduce(OverviewSpent()) { $0 + $1.spent(\.today) }
        let chats = Set(tasks.flatMap(\.chats).filter { $0.today.price > 0 }.map(\.id))
        HStack(spacing: Metrics.gapWide) {
            Text("Not in a pull request").font(.ui(TextSize.body))
            Spacer(minLength: Metrics.gapWide)
            Text("\(chats.count) chats").font(.ui(TextSize.caption).monospacedDigit())
            Text(spent.words ?? "").font(.ui(TextSize.body).monospacedDigit())
                .frame(minWidth: TextSize.of(TodayLine.amount), alignment: .trailing).fixedSize()
                .help(spent.ofWeeks(app.catalog.name) ?? "")
        }
        .foregroundStyle(.secondary).lineLimit(1)
        .padding(.leading, TodayLine.indent).padding(.trailing, Metrics.inset).frame(minHeight: TodayLine.height)
        .accessibilityElement(children: .combine)
    }
}

/// Merge, which opens GitHub's ways to merge under itself, as the pull request's own tab does.
private struct MergeButton: NSViewRepresentable {
    let task: OverviewTask, model: OverviewModel

    final class Target: NSObject {
        var press: (NSView) -> Void = { _ in }
        @MainActor @objc func pressed(_ sender: NSView) { press(sender) }
    }
    func makeCoordinator() -> Target { Target() }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            title: String(localized: "Merge"), target: context.coordinator, action: #selector(Target.pressed(_:)))
        button.controlSize = .small
        button.font = .ui(TextSize.caption)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.press = { [task, model] button in
            guard let pr = task.pr, let repo = task.repo else { return }
            let folder = task.chats.lazy.compactMap { $0.session.flatMap(model.app.session)?.worktreeId }.first
            let merging = PRMerging(app: model.app, repoId: repo, pr: pr, folder: folder)
            button.popUpMenuBelow(merging.menu { model.mergedOne(in: repo) })
        }
    }
}
