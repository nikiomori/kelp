import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The "overview:" screen (Window › Agents Overview), which belongs to no project: every chat of the day at once. "Now"
/// is what to do and what came of it (`OverviewNow`), under the field that starts or asks for more. "Today" says what
/// got done in each project and what waits there (`OverviewToday`), "7 Days" what each piece of work cost
/// (`OverviewWeek`).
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
        let cards = model.cards, told = model.told(beside: beside).map { [$0] } ?? []
        let now = NowGroups(cards + told, needing: Session.needingYou(app), beside: beside)
        let costs = model.costs, talks = field != nil && OverviewTab.showsField(app)
        VStack(spacing: 0) {
            bar(facts(now, costs))
            // Over the page rather than in it, so it keeps the keyboard while the page is read and as it scrolls.
            if page == .now, let field, talks || OverviewOffer.shows(app) {
                Group {
                    if talks { FieldBox(field: field) } else { OverviewOffer(app: app) { field.focus() } }
                }
                .frame(maxWidth: OverviewNow.column)
                .padding(.horizontal, Metrics.pageInset).padding(.top, Metrics.pageTop)
            }
            // Until the first read is in, it isn't known who worked today, nor what it cost.
            LoadingPage(
                page == .now ? String(localized: "Reading the history…") : String(localized: "Adding up the cost…"),
                until: page == .now ? model.loaded : model.loaded && (costs != nil || model.workFailed != nil)
            ) {
                if isEmpty(now, costs) {
                    empty(talks: talks)
                } else {
                    ScrollView {
                        // Redrawn each minute, because the waits get longer while nothing else changes.
                        TimelineView(.periodic(from: .now, by: 60)) { _ in
                            VStack(alignment: .leading, spacing: Metrics.blockGap) {
                                failure
                                switch page {
                                case .now: self.now(now, costs)
                                case .today: if let costs { OverviewToday(costs: costs, model: model) }
                                case .week: if let costs { OverviewWeek(costs: costs, app: app) }
                                }
                            }
                            .padding(.horizontal, Metrics.pageInset).padding(.vertical, Metrics.pageTop)
                            .frame(maxWidth: OverviewNow.column + 2 * Metrics.pageInset).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .fontDesign(app.themes.chromeDesign)
        .watchingPlans(app)
        // The history and the turns are read again whenever a chat's status changes, the last read cancelled.
        .task(id: model.stamp) { if reads { await model.load(since: model.today) } }
        // The costs too, and each minute an agent is at work: the limits come with what was used by then.
        .onChange(of: model.stamp, initial: true) { if reads { model.readCosts() } }
        .onChange(of: app.latest(LimitsEvent.self)?.usage) { if reads { model.readCosts(after: 60) } }
        .onChange(of: model.openPRs) { old, _ in if reads { model.openPRsChanged(from: old) } }
        .onAppear { model.follow(cards) }
        .onChange(of: cards.map(\.id)) { model.follow(cards) }
        .onDisappear { model.stop() }
    }

    /// Overview's own chat while it is open beside the page, where it asks for itself.
    private var beside: String? { app.workbench.chatBeside }

    private func bar(_ facts: String) -> some View {
        ContentBar {
            Text(facts).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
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

    /// What the bar says of the page.
    private func facts(_ now: NowGroups, _ costs: OverviewCosts?) -> String {
        switch page {
        case .now: Self.facts(now.sessions.compactMap { model.project(of: $0.id) })
        case .today: costs.map { OverviewToday.facts($0, since: model.today) } ?? ""
        case .week: costs.map(OverviewWeek.facts) ?? ""
        }
    }

    private func isEmpty(_ now: NowGroups, _ costs: OverviewCosts?) -> Bool {
        switch page {
        case .now: now.isEmpty && model.later.isEmpty && !OverviewDone.shows(costs, since: model.today)
        case .today: costs?.projects(since: model.today).isEmpty ?? true
        case .week: costs?.groups.isEmpty ?? true
        }
    }

    /// Now's facts: how many chats in how many projects, as Artifacts counts its pages; nothing when there are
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

    /// The line of the page's read that failed, with Try Again.
    @ViewBuilder private var failure: some View {
        if page == .now, let failed = model.failed {
            FailureLine(failed) { Task { await model.load(since: model.today) } }
        }
        if page != .now, let failed = model.workFailed { FailureLine(failed) { model.readCosts() } }
    }

    @ViewBuilder private func now(_ groups: NowGroups, _ costs: OverviewCosts?) -> some View {
        if let costs, OverviewDone.shows(costs, since: model.today) {
            OverviewDone(costs: costs, since: model.today) { page = .today }
        }
        OverviewNow(groups: groups, later: model.later, app: app, costs: costs, project: model.project(of:))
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
