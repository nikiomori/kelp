import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The "overview:" screen (Window › Agents Overview), which belongs to no project: every chat of the day at once. "Now"
/// is what to do and what came of it (`OverviewNow`), under the field that starts or asks for more. "Today" sums the
/// day: who asks, how long the agents worked and waited for the user, what changed, and each chat's day over the hours.
/// "7 Days" sums the week: by day, by project, and the longest waits.
struct OverviewView: View {
    enum Page: Int, CaseIterable {
        case now, today, week
        var title: String {
            switch self {
            case .now: String(localized: "Now")
            case .today: String(localized: "Today")
            case .week: String(localized: "7 Days")
            }
        }
    }
    let app: AppModel
    /// What starts or asks for something, at the top of Now while it can be used here (`OverviewTab.showsField`).
    let field: OverviewField?
    @State private var model: OverviewModel
    @State private var page = Page.now

    /// Whether the tab reads the history and turns from the daemon; a picture of a made-up day doesn't.
    private let reads: Bool

    init(app: AppModel, model: OverviewModel? = nil, page: Page = .now, field: OverviewField? = nil) {
        self.app = app
        self.field = field
        reads = model == nil
        _model = State(initialValue: model ?? OverviewModel(app: app))
        _page = State(initialValue: page)
    }

    /// The page as a view that fills the room it's given and asks for none.
    static func hosted(_ app: AppModel, field: OverviewField) -> NSView {
        let page = NSHostingView(
            rootView: OverviewView(app: app, field: field)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        page.sizingOptions = []
        return page
    }

    var body: some View {
        let cards = model.cards, now = NowGroups(cards, needing: Session.needingYou(app), beside: beside)
        let chats = chats(cards, now), talks = field != nil && OverviewTab.showsField(app)
        VStack(spacing: 0) {
            bar(chats)
            Divider()
            // Over the page rather than in it, so it keeps the keyboard while the page is read and as it scrolls.
            if page == .now, let field, talks || OverviewOffer.shows(app) {
                Group {
                    if talks { FieldBox(field: field) } else { OverviewOffer(app: app) { field.focus() } }
                }
                .frame(maxWidth: OverviewNow.column)
                .padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.pageTop)
            }
            // Until the first read is in, it isn't known who worked today, and the week would show today's figures.
            LoadingPage(String(localized: "Reading the history…"), until: model.loaded) {
                if page == .now ? now.isEmpty : chats.isEmpty {
                    empty(talks: talks)
                } else {
                    GeometryReader { tab in
                        let width = tab.size.width - Self.scroller - 2 * Metrics.pageInset
                        ScrollView {
                            // Redrawn each minute, because the day's lines grow and the waits get longer while nothing
                            // else changes.
                            TimelineView(.periodic(from: .now, by: 60)) { _ in
                                Group {
                                    switch page {
                                    case .now: self.now(now)
                                    case .today: today(cards, width)
                                    case .week: OverviewWeek(model: model, width: width)
                                    }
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
        .task(id: "\(page == .week)|\(model.stamp)") { if reads { await model.load(since: start) } }
        .onAppear { model.follow(cards) }
        .onChange(of: cards.map(\.id)) { model.follow(cards) }
        .onDisappear { model.stop() }
    }

    /// What a scroll bar that is always shown takes of the page's width.
    private static var scroller: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    private var start: Date {
        let today = model.today
        return page == .week ? Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today : today
    }

    /// Overview's own chat while it is open beside the page, where it asks for itself.
    private var beside: String? { app.workbench.chatBeside }

    private func bar(_ chats: [String]) -> some View {
        ContentBar {
            Text(Self.facts(chats)).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Segments(
                labels: Page.allCases.map(\.title), name: String(localized: "Period"),
                selection: Binding {
                    page.rawValue
                } set: {
                    page = Page(rawValue: $0) ?? .now
                }
            )
            .fixedSize()
            OverviewMenu.Button(app: app).fixedSize()
        }
    }

    /// The project of each chat the page shows.
    private func chats(_ cards: [OverviewCard], _ now: NowGroups) -> [String] {
        switch page {
        case .now: now.sessions.compactMap { model.project(of: $0.id) }
        case .today: cards.map(\.project)
        case .week: model.lines.keys.compactMap(model.project(of:))
        }
    }

    /// The header's facts: how many chats in how many projects, as Artifacts counts its pages; nothing when there are
    /// none, which the page says itself.
    static func facts(_ projects: [String]) -> String {
        projects.isEmpty ? "" : String(localized: "\(projects.count) chats · \(Set(projects).count) projects")
    }

    /// A period with no chats: centred in the page, as Artifacts', Tasks' and History's empty states are, under the
    /// line of a read that failed.
    private func empty(talks: Bool) -> some View {
        VStack(spacing: 0) {
            failure.padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.pageTop)
            if page == .week {
                EmptyState(String(localized: "No Chats in 7 Days"), symbol: "rectangle.3.group") {
                    Text("Chats from the last 7 days show up here.")
                }
            } else {
                EmptyState(String(localized: "No Chats Today"), symbol: "rectangle.3.group") {
                    if page == .now, talks {
                        Text("Ask for something above, or start a chat in a project.")
                    } else {
                        Text("Chats you start or talk to today show up here.")
                    }
                }
            }
        }
    }

    /// The line of a read that failed, with Try Again.
    @ViewBuilder private var failure: some View {
        if let failed = model.failed { FailureLine(failed) { Task { await model.load(since: start) } } }
    }

    private func now(_ groups: NowGroups) -> some View {
        VStack(alignment: .leading, spacing: Metrics.blockGap) {
            failure
            OverviewNow(groups: groups, app: app, project: model.project(of:))
        }
        .frame(maxWidth: OverviewNow.column).frame(maxWidth: .infinity)
    }

    /// Today in a page `width` wide.
    private func today(_ cards: [OverviewCard], _ width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Metrics.blockGap) {
            failure
            OverviewPlate(stats: todayStats(cards), width: width)
            VStack(alignment: .leading, spacing: Metrics.gapWide) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    Text("Day").font(.ui(TextSize.body, weight: .semibold))
                    DayLegend()
                }
                OverviewDay(cards: cards.filter { !$0.line.spans.isEmpty }, hours: model.hours(cards), app: app)
            }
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
        let shared = OverviewModel.sharedFile(cards)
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
                note: shared.map { String(localized: "2 chats edit \(($0 as NSString).lastPathComponent)") }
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

/// The field in the page, in a box like a chat's message field.
struct FieldBox: View {
    let field: OverviewField
    var body: some View {
        Host(field: field).fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Metrics.inset).padding(.trailing, Metrics.gap).padding(.vertical, Metrics.gap)
            .fieldBox()
    }

    private struct Host: NSViewRepresentable {
        let field: OverviewField
        func makeNSView(context: Context) -> OverviewField { field }
        func updateNSView(_ view: OverviewField, context: Context) {}
    }
}

extension View {
    /// The outline of the field, and of the offer that stands in its place.
    func fieldBox() -> some View {
        overlay(
            RoundedRectangle(cornerRadius: Metrics.radiusLG, style: .continuous)
                .strokeBorder(Color(nsColor: .tertiaryLabelColor), lineWidth: Metrics.hairline))
    }
}
