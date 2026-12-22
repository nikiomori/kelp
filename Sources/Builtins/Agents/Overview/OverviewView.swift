import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The "overview:" screen (Window › Agents Overview), which belongs to no project: every chat of the day at once. A
/// summary plate says who asks now, how long the agents worked and how long they waited for the user, what changed and
/// how much of the plan is used. Under it the board puts each chat in the stage of its work (`OverviewStage`), and the
/// day draws each chat's work and waits over the hours. Beside them, or over them in a tab too narrow for both, Needs
/// Attention lists what holds the work up (`Insight`). "7 Days" sums the week instead: by day, by project, and the
/// longest waits.
struct OverviewView: View {
    private static let insightsWidth: CGFloat = 260   // the insights' column
    let app: AppModel
    @State private var model: OverviewModel
    @State private var week = false
    @State private var quickLook = QuickLook()

    /// Whether the tab reads the history and turns from the daemon; a picture of a made-up day doesn't.
    private let reads: Bool

    init(app: AppModel, model: OverviewModel? = nil, week: Bool = false) {
        self.app = app
        reads = model == nil
        _model = State(initialValue: model ?? OverviewModel(app: app))
        _week = State(initialValue: week)
    }

    /// The board as a view that fills the room it's given and asks for none.
    static func hosted(_ app: AppModel) -> NSView {
        let board = NSHostingView(
            rootView: OverviewView(app: app).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        board.sizingOptions = []
        return board
    }

    var body: some View {
        let cards = model.cards
        VStack(spacing: 0) {
            bar(cards)
            Divider()
            // Until the first read is in, the stages and the day aren't known: the board would show its chats in the
            // wrong columns, and the week today's figures.
            LoadingPage(String(localized: "Reading the history…"), until: model.loaded) {
                if chats(cards).isEmpty {
                    empty
                } else {
                    GeometryReader { tab in
                        let width = tab.size.width - Self.scroller - 2 * Metrics.pageInset
                        ScrollView {
                            // Redrawn each minute, because the day's lines grow and the waits get longer while nothing
                            // else changes.
                            TimelineView(.periodic(from: .now, by: 60)) { _ in
                                Group {
                                    if week { OverviewWeek(model: model, width: width) } else { today(cards, width) }
                                }
                                .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
        .fontDesign(app.themes.chromeDesign)
        .watchingPlans(app)
        // The history and the turns are read again whenever a chat's status changes, the last read cancelled.
        .task(id: "\(week)|\(model.stamp)") { if reads { await model.load(since: start) } }
        .onAppear { model.follow(cards) }
        .onChange(of: cards.map(\.id)) { model.follow(cards) }
        .onDisappear {
            model.stop()
            quickLook.close()
        }
    }

    /// What a scroll bar that is always shown takes of the page's width.
    private static var scroller: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    private var start: Date {
        let today = model.today
        return week ? Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today : today
    }

    private func bar(_ cards: [OverviewCard]) -> some View {
        ContentBar {
            Text(Self.facts(chats(cards))).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Segments(
                labels: [String(localized: "Today"), String(localized: "7 Days")], name: String(localized: "Period"),
                selection: Binding {
                    week ? 1 : 0
                } set: {
                    week = $0 == 1
                }
            )
            .fixedSize()
        }
    }

    /// The project of each chat the period shows: today's cards, or the week's chats.
    private func chats(_ cards: [OverviewCard]) -> [String] {
        week ? model.lines.keys.compactMap(model.project(of:)) : cards.map(\.project)
    }

    /// The header's facts: how many chats in how many projects, as Artifacts counts its pages; nothing when there are
    /// none, which the page says itself.
    static func facts(_ projects: [String]) -> String {
        projects.isEmpty ? "" : String(localized: "\(projects.count) chats · \(Set(projects).count) projects")
    }

    /// A period with no chats: centred in the page, as Artifacts', Tasks' and History's empty states are. The week's
    /// keeps the line of a read that failed over it.
    private var empty: some View {
        VStack(spacing: 0) {
            if week, let failed = model.failed {
                FailureLine(failed) { Task { await model.load(since: start) } }
                    .padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.pageTop)
            }
            if week {
                EmptyState(String(localized: "No Chats in 7 Days"), symbol: "rectangle.3.group") {
                    Text("Chats from the last 7 days show up here.")
                }
            } else {
                EmptyState(String(localized: "No Chats Today"), symbol: "rectangle.3.group") {
                    Text("Chats you start or talk to today show up here.")
                }
            }
        }
    }

    /// Today in a page `width` wide. Needs Attention stands beside the rest while the four stages keep their room.
    private func today(_ cards: [OverviewCard], _ width: CGFloat) -> some View {
        let insights = model.insights(cards), left = width - Metrics.blockGap - Self.insightsWidth
        let beside = !insights.isEmpty && left >= OverviewBoard.narrowest, room = beside ? left : width
        return HStack(alignment: .top, spacing: Metrics.blockGap) {
            VStack(alignment: .leading, spacing: Metrics.blockGap) {
                if !insights.isEmpty, !beside { InsightsColumn(insights: insights, app: app) }
                if let failed = model.failed {
                    FailureLine(failed) { Task { await model.load(since: start) } }
                }
                OverviewPlate(stats: todayStats(cards), width: room)
                let hours = model.hours(cards)
                section(
                    String(localized: "Stages"),
                    String(localized: "the column is where the work is; the mark is what the agent does")
                ) {
                    OverviewBoard(cards: cards, hours: hours, app: app, width: room) {
                        quickLook.show($0, app: app)
                    }
                }
                section(String(localized: "Day"), nil, legend: true) {
                    OverviewDay(cards: cards.filter { !$0.line.spans.isEmpty }, hours: hours, app: app)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if beside {
                InsightsColumn(insights: insights, app: app).frame(width: Self.insightsWidth)
            }
        }
    }

    /// A titled part of the page: its heading close over it.
    private func section(
        _ title: String, _ note: String?, legend: Bool = false, @ViewBuilder _ content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Text(title).font(.ui(TextSize.body, weight: .semibold))
                if let note { Text(note).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1) }
                if legend { DayLegend() }
            }
            content()
        }
    }

    /// The plate's figures for today.
    private func todayStats(_ cards: [OverviewCard]) -> [OverviewPlate.Stat] {
        let asking = cards.filter { $0.session.status == .waiting },
            working = cards.filter { $0.session.status == .working }
        let longest = asking.max { ($0.line.waitsNow ?? 0) < ($1.line.waitsNow ?? 0) }
        let lines = cards.map(\.line), now = Date()
        let peak = DayLine.atOnce(lines, from: model.since, to: now, step: 300).max() ?? 0
        let worked = lines.reduce(0) { $0 + $1.worked }, waited = lines.reduce(0) { $0 + $1.waited }
        let longestWait = lines.flatMap { $0.spans.filter { $0.kind != .worked } }.map(\.length).max() ?? 0
        let added = cards.reduce(0) { $0 + $1.added }, removed = cards.reduce(0) { $0 + $1.removed }
        let files = Set(cards.flatMap { c in (c.turn?.files ?? []).map { c.folder + "/" + $0.path } }).count
        let prs = cards.compactMap(\.pr)
        let open = Set(prs.filter { $0.state == "OPEN" }.map(\.number)).count
        let merged = Set(prs.filter { $0.state == "MERGED" }.map(\.number)).count
        let failed = prs.first { $0.state == "OPEN" && $0.checks.failed > 0 }
        let shared = Insight.sharedFile(model.insightChats(cards))
        var stats: [OverviewPlate.Stat] = [
            .init(
                value: String(localized: "\(asking.count) asking · \(working.count) working"), orange: !asking.isEmpty,
                note: longest.map {
                    String(localized: "“\($0.session.displayTitle)” has waited \(shortSpan($0.line.waitsNow ?? 0))")
                } ?? String(localized: "no one waits for you")),
            .init(
                value: shortSpan(worked, units: 2),
                note: String(localized: "agents worked today · up to \(peak) at once")),
            .init(
                value: shortSpan(waited, units: 2),
                note: String(localized: "agents waited for you · longest \(shortSpan(longestWait, units: 2))")),
            .init(
                value: "", added: added, removed: removed,
                note: shared.map { String(localized: "2 chats edit \(($0.file as NSString).lastPathComponent)") }
                    ?? String(localized: "files in the last turns: \(files)")),
            .init(
                value: String(localized: "\(open) PR · \(merged) merged"),
                note: failed.map { String(localized: "CI failed in #\($0.number)") }
                    ?? String(localized: "pull requests of today’s chats"))
        ]
        if let limit = model.limit {
            stats.append(
                .init(
                    value: "\(Int((limit.used * 100).rounded())) %",
                    note: limit.name + (limit.resets.map { " · \($0)" } ?? ""),
                    meter: limit.used))
        }
        return stats
    }
}

/// Answers an asking chat from the overview with the card the Dock strip shows (`StripCard`), by the pointer. A click
/// elsewhere in Kelp, ⎋ or an answer closes it.
@MainActor
final class QuickLook {
    private var card: StripCard?
    private var monitor: Any?

    func show(_ s: Session, app: AppModel, apart: Bool = false) {
        close()
        let asking = app.sessions.filter { $0.status == .waiting && app.worktree($0.worktreeId)?.archived == false }
        let places = SameQuestion.places(
            asking, project: { app.worktree($0.worktreeId)?.repoId }, apart: apart ? [s.id: s.summary] : [:])
        let group = SameQuestion.place(of: s.id, in: places).map { places[$0] } ?? []
        // One by One shows the clicked chat's own card: the others are in the overview beside it.
        let made = StripCard(s, app: app, fullScreen: false, group: group) { [weak self] end in
            if end == .apart { self?.show(s, app: app, apart: true) } else { self?.close() }
        }
        card = made
        let at = NSEvent.mouseLocation
        made.show(by: NSRect(x: at.x, y: at.y, width: 1, height: 1), in: NSScreen.main?.visibleFrame, at: .bottomLeft)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if !(event.window is StripPanel) { self?.close() }
            return event
        }
    }

    func close() {
        card?.close()
        card = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
