import Core
import DesignKit
import KelpKit
import SwiftUI

/// The day by project and the week by piece of work: what was merged, how long the agents were at it, and what it cost.
struct OverviewDays: View {
    let stage: Stage
    private var model: OverviewModel { stage.model }
    private var isToday: Bool { stage.place.page == .today }

    var body: some View {
        StageFrame(below: stage.below) {
            let way = StageHead(app: stage.app, words: "", back: stage.back)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.gapWide) {
                    period
                    way
                }
                VStack(alignment: .leading, spacing: 0) {
                    way
                    period
                }
            }
        } content: {
            StageTitle(words: title)
            if let failed = model.workFailed { FailureLine(failed) { model.readCosts() } }
            if let costs = stage.costs {
                DayLines(
                    costs: costs, app: stage.app, place: stage.place, isToday: isToday, start: start,
                    goals: isToday ? [] : goals, wide: stage.wide)
            } else if model.workFailed == nil {
                LoadingPage(String(localized: "Adding up the cost…"), until: false) { EmptyView() }
                    .frame(height: Metrics.emptyLift * 4)
            }
        } foot: {
            EmptyView()
        }
    }

    private var period: some View {
        Segments(
            labels: [String(localized: "Today"), String(localized: "7 Days")], name: String(localized: "Period"),
            selection: Binding {
                isToday ? 0 : 1
            } set: {
                stage.place.show($0 == 0 ? .today : .week)
            }
        )
        .fixedSize()
    }

    /// The goals the stage can show, each with its tasks' chats. A chat restarted since goes by both its ids.
    private var goals: [OverviewCosts.Goal] {
        let app = stage.app
        return app.trees.filter { $0.state != .stopped }.map { tree -> OverviewCosts.Goal in
            let chats = tree.tasks.flatMap { [$0.chat, app.chat(of: $0)?.id].compactMap { $0 } }
            return .init(id: tree.id, name: tree.name, project: stage.project(tree.repoId), chats: Set(chats))
        }
    }

    /// When the day began, or the first of the 7 days.
    private var start: Date {
        isToday ? model.today : Calendar.current.date(byAdding: .day, value: -6, to: model.today) ?? model.today
    }
    private var title: String {
        if isToday { return start.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
        return (start..<model.today).formatted(.interval.day().month(.wide))
    }
}

/// What the title of the day or the week stands over. It gets the costs and the goals and not the stage, so it is
/// drawn again only when one of them is another, and not at every step of a chat.
struct DayLines: View {
    static let fold = 12   // the lines shown before the rest fold
    let costs: OverviewCosts, app: AppModel, place: OverviewPlace
    let isToday: Bool, start: Date, goals: [OverviewCosts.Goal], wide: Bool
    @State private var unfolded = false

    var body: some View {
        let lines = isToday ? costs.today(since: start) : costs.week(since: start, goals: goals)
        if lines.isEmpty {
            empty
        } else {
            StageWords(words: costs.facts(since: start, isToday ? \.today : \.week, inProjects: isToday))
            list(lines)
        }
    }

    private func list(_ lines: [OverviewLine]) -> some View {
        let most = FoldLine.shown(lines.count, most: Self.fold)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(unfolded ? lines : Array(lines.prefix(most))) { line in
                if line.id != lines.first?.id { Divider() }
                DayLine(line: line, app: app, wide: wide, open: open(line))
            }
            if most < lines.count {
                Divider()
                FoldLine(
                    rest: unfolded ? 0 : lines.count - most, indent: 0, height: TextSize.of(Metrics.rowSection)
                ) {
                    unfolded.toggle()
                }
            }
        }
    }

    private var empty: some View {
        EmptyState(
            isToday ? String(localized: "No Chats Today") : String(localized: "No Chats in 7 Days"),
            symbol: "rectangle.3.group", lifted: false
        ) {
            Text(
                isToday
                    ? "Chats you start or talk to today show up here." : "Chats from the last 7 days show up here.")
        }
    }

    /// What a click on a line shows, or nil where it only tells.
    private func open(_ line: OverviewLine) -> (() -> Void)? {
        if let goal = line.goal { return { [place] in place.show(.goal(goal)) } }
        return line.task.map { task in { [app] in task.open(app) } }
    }
}

/// A line of the day or the week. In a narrow page the time follows the words under the name.
private struct DayLine: View {
    private static let time: CGFloat = 80, cost: CGFloat = 72   // the columns at the right, at the least
    let line: OverviewLine, app: AppModel, wide: Bool
    let open: (() -> Void)?

    var body: some View {
        if let open {
            Button(action: open) { content }.buttonStyle(PointerButtonStyle(flush: true))
        } else {
            content
        }
    }

    private var content: some View {
        let worked = line.worked >= 60 ? shortSpan(line.worked, units: 2) : ""
        return HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            VStack(alignment: .leading, spacing: Metrics.gapTight) {
                Text(verbatim: line.name).font(.ui(TextSize.body, weight: .semibold))
                Text(verbatim: wide || worked.isEmpty ? line.words : line.words + ", " + worked)
                    .font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            Spacer(minLength: Metrics.gapWide)
            if wide { figure(worked, Self.time) }
            figure(line.spent.words ?? "", Self.cost).help(line.spent.ofWeeks(app.catalog.name) ?? "")
        }
        .lineLimit(1).padding(.vertical, Metrics.inset)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func figure(_ words: String, _ width: CGFloat) -> some View {
        Text(verbatim: words).font(.ui(TextSize.body).monospacedDigit()).foregroundStyle(.secondary)
            .frame(minWidth: TextSize.of(width), alignment: .trailing).fixedSize()
    }
}
