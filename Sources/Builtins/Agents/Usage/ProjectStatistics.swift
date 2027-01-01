import AppKit
import Core
import CoreUsage
import DesignKit
import KelpKit
import SwiftUI

/// What went on in a project, at the foot of its empty workspace: the last 30 days in four figures, and a year of days
/// shaded by what each cost. The day under the pointer says what it holds. A click opens Usage narrowed to the project.
struct ProjectStatistics: View {
    let statistics: UsageProject.Result
    let year: ProjectYear
    let agentName: (String) -> String
    let open: () -> Void
    /// The page's width here, which the figures' rows and the weeks shown follow (`StatisticsHost`).
    var width = Metrics.pageColumn
    @State private var pointed: ProjectYear.Place?

    /// Reads the project's statistics for its start page, or returns nil when there is nothing to count. Nobody asked
    /// for them, so a read that fails leaves them out (`quiet`).
    static func view(_ app: AppModel, _ workspace: Worktree) async -> NSView? {
        guard let project = app.repo(workspace.repoId)?.name,
            let read = await app.quiet(UsageProject(worktreeId: workspace.id), timeout: 120), !read.days.isEmpty
        else { return nil }
        return StatisticsHost(
            rootView: ProjectStatistics(
                statistics: read, year: ProjectYear(read), agentName: app.catalog.name,
                open: {
                    UsageNarrowing.open(app, only: .project(project))
                }))
    }

    var body: some View {
        let figures = self.figures
        VStack(alignment: .leading, spacing: Self.blockGap) {
            if !figures.isEmpty {
                block(Text("Last 30 Days")) { grid(figures) }
            }
            if !year.isEmpty {
                block(Text("Last \(ProjectYear.months(in: weeks)) Months")) { calendar }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The page ends here, so the room a day's card needs under the calendar is the block's own.
        .padding(.bottom, year.isEmpty ? 0 : Self.cardRoom)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Open Usage"))
        .accessibilityAction { open() }
    }

    private static let blockGap: CGFloat = 18   // between the figures and the calendar
    private static let cardRoom: CGFloat = 52

    private func block(_ title: Text, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            title.sectionTitle()
            content()
        }
    }

    // MARK: The last 30 days

    struct Figure: Equatable { var number: String, words: String }

    /// The figures there are: a zero is left out.
    private var figures: [Figure] { Self.figures(statistics, name: agentName) }
    static func figures(_ statistics: UsageProject.Result, name: (String) -> String) -> [Figure] {
        let cost = statistics.agents.reduce(0) { $0 + $1.cost }
        var figures: [Figure] = []
        if statistics.commits > 0 { figures.append(counted(String(localized: "\(statistics.commits) commits"))) }
        if statistics.chats > 0 { figures.append(counted(String(localized: "\(statistics.chats) chats"))) }
        if cost > 0, let most = statistics.agents.first {
            figures += [
                Figure(number: UsageReportView.dollars(cost), words: String(localized: "at API prices")),
                Figure(number: UsageView.percent(most.cost / cost), words: String(localized: "by \(name(most.name))"))
            ]
        }
        return figures
    }

    /// "1,977 commits" as its number and its words, which every language writes in that order, so the words agree with
    /// the number.
    static func counted(_ text: String) -> Figure {
        let words = text.firstIndex { $0.isLetter } ?? text.endIndex
        return Figure(number: text[..<words].trimmingCharacters(in: .whitespaces), words: String(text[words...]))
    }

    /// Four in a row, or two where the page is narrow.
    private func grid(_ figures: [Figure]) -> some View {
        let columns = width < Metrics.pageNarrow ? 2 : 4
        return VStack(alignment: .leading, spacing: Metrics.inset) {
            ForEach(Array(stride(from: 0, to: figures.count, by: columns)), id: \.self) { first in
                HStack(alignment: .top, spacing: Metrics.inset) {
                    ForEach(first..<first + columns, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 0) {
                            if figures.indices.contains(index) {
                                Text(figures[index].number).font(.ui(TextSize.title, weight: .semibold))
                                    .monospacedDigit()
                                Text(figures[index].words).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: The year

    /// From one day's square to the next: a year is as wide as the page's column.
    private static let pitch = Metrics.pageColumn / CGFloat(ProjectYear.weeks)
    private static let side = pitch - Metrics.stroke
    /// The weeks that fit. A narrower page shows fewer, not smaller ones.
    private var weeks: Int { min(ProjectYear.weeks, max(1, Int((width + Metrics.stroke) / Self.pitch))) }
    private var firstWeek: Int { ProjectYear.weeks - weeks }
    private static let daysHeight = 7 * pitch

    private var calendar: some View {
        Canvas { context, _ in
            var squares = [Path](repeating: Path(), count: NSColor.calendarShades.count)
            for week in firstWeek..<ProjectYear.weeks {
                for weekday in 0..<7 {
                    let place = ProjectYear.Place(week: week, weekday: weekday)
                    guard year.holds(place) else { continue }
                    squares[year.shade(place)].addRoundedRect(
                        in: square(place),
                        cornerSize: CGSize(width: Metrics.hairline / 2, height: Metrics.hairline / 2))
                }
            }
            for (path, shade) in zip(squares, NSColor.calendarShades) {
                context.fill(path, with: .color(Color(nsColor: shade)))
            }
            for month in year.months(from: firstWeek) {
                context.draw(
                    Text(month.name).font(.ui(TextSize.caption)).foregroundStyle(.secondary),
                    at: CGPoint(
                        x: square(.init(week: month.week, weekday: 0)).minX, y: Self.daysHeight + Metrics.lineGap),
                    anchor: .topLeading)
            }
            if let pointed {
                let edge = square(pointed).insetBy(dx: -Metrics.underline / 2, dy: -Metrics.underline / 2)
                context.stroke(
                    Path(roundedRect: edge, cornerRadius: Metrics.markRadius),
                    with: .color(Color(nsColor: .labelColor)), lineWidth: Metrics.underline)
            }
        }
        .frame(height: Self.daysHeight + Metrics.lineGap + TextSize.of(Metrics.iconSlot))
        .onContinuousHover { phase in
            guard case .active(let point) = phase else { return pointed = nil }
            let place = ProjectYear.Place(
                week: firstWeek + Int(point.x / Self.pitch), weekday: Int(point.y / Self.pitch))
            pointed = point.x >= 0 && point.y >= 0 && place.week < ProjectYear.weeks && year.holds(place) ? place : nil
        }
        .overlay(alignment: .topLeading) {
            if let pointed { card(pointed) }
        }
        .accessibilityHidden(true)   // the figures say it in words
    }

    private func square(_ place: ProjectYear.Place) -> CGRect {
        CGRect(
            x: CGFloat(place.week - firstWeek) * Self.pitch, y: CGFloat(place.weekday) * Self.pitch, width: Self.side,
            height: Self.side)
    }

    private static let cardWidth: CGFloat = 190

    /// The day under the pointer in words, under the calendar so it covers no day, as near the day as the page's sides
    /// let it.
    private func card(_ place: ProjectYear.Place) -> some View {
        let most = max(Metrics.gapTight, width - Self.cardWidth - Metrics.gapTight)
        return VStack(alignment: .leading, spacing: Metrics.lineGap) {
            Text(year.date(place).formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .fontWeight(.semibold)
            ForEach(Self.lines(year.days[place]), id: \.self) { Text($0).foregroundStyle(.secondary) }
        }
        .font(.ui(TextSize.row))
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapTight + Metrics.gap)
        .frame(width: Self.cardWidth, alignment: .leading)
        .floatingCard()
        .offset(
            x: min(most, max(Metrics.gapTight, square(place).midX - Self.cardWidth / 2)),
            y: Self.daysHeight + Metrics.gap
        )
        .allowsHitTesting(false)
    }

    /// What a day's card says under its date: "20 commits · 4 chats", then its cost. A zero is left out.
    static func lines(_ day: UsageProject.Day?) -> [String] {
        guard let day else { return [] }
        let counts = [
            day.commits > 0 ? String(localized: "\(day.commits) commits") : nil,
            day.chats > 0 ? String(localized: "\(day.chats) chats") : nil
        ].compactMap { $0 }.joined(separator: " · ")
        let cost = day.cost > 0 ? UsageReportView.dollars(day.cost) + " " + String(localized: "at API prices") : ""
        return [counts, cost].filter { !$0.isEmpty }
    }
}

/// Holds the statistics at the width the page gives them, and is as tall as they are at it: measured by itself, the
/// block took the height it has at its widest, and in a narrow pane its second row of figures ran over what is above.
final class StatisticsHost: NSHostingView<ProjectStatistics> {
    required init(rootView: ProjectStatistics) {
        super.init(rootView: rootView)
        sizingOptions = [.intrinsicContentSize]
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // A hosting view gives way to its page by default: the page grows and scrolls for the block instead.
        setContentCompressionResistancePriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        guard size.width > 0, size.width != rootView.width else { return }
        rootView.width = size.width
        invalidateIntrinsicContentSize()
    }
}

/// What Usage is to open narrowed to, from a click on a project's statistics or on an agent's limits until the tab
/// takes it.
@MainActor
@Observable
final class UsageNarrowing {
    /// A project by name, or an agent by id.
    enum Only: Equatable { case project(String), agent(String) }
    var only: Only?

    /// Opens Usage, narrowed to `only` when there is one.
    static func open(_ app: AppModel, only: Only?) {
        app.part(UsageNarrowing.init).only = only
        app.workbench.open("usage:")
    }
}
