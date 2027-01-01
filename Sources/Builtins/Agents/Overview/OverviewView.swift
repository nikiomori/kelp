import AppKit
import Core
import CoreUsage
import DesignKit
import KelpKit
import SwiftUI

/// The "overview:" screen (Window › Agents Overview), which belongs to no project. In its middle is a conversation, the
/// manager's or the one the user opened (`TalkPage`), and at the right the work: what waits for the user, what each
/// agent does and what is done (`WorkPanel`). The merges, the day and the manager's own chat stand where the
/// conversation does. In a narrow window the work is a line over the conversation.
struct OverviewView: View {
    /// The widest a page beside the work runs, the least that has room for things side by side, and the least for the
    /// work beside a conversation.
    static let column: CGFloat = 740, wide: CGFloat = 460, beside: CGFloat = 800
    let app: AppModel
    let field: OverviewField?
    @State private var model: OverviewModel
    /// What it shows.
    let place: OverviewPlace

    /// Whether the tab reads the history and turns from the daemon; a picture of a made-up day doesn't.
    private let reads: Bool

    init(
        app: AppModel, model: OverviewModel? = nil, place: OverviewPlace = OverviewPlace(), field: OverviewField? = nil
    ) {
        self.app = app
        self.field = field
        self.place = place
        reads = model == nil
        _model = State(initialValue: model ?? OverviewModel(app: app))
    }

    var body: some View {
        GeometryReader { room in
            // Drawn again as time passes, because the waits get longer and a plan is whole while nothing else changes.
            TimelineView(.periodic(from: .now, by: 30)) { _ in page(room.size.width) }
        }
        .fontDesign(app.themes.chromeDesign)
        .watchingPlans(app)
        // The history and the turns are read again whenever a chat's status changes, the last read cancelled.
        .task(id: model.stamp) { if reads { await model.load(since: model.today) } }
        // The costs too, and each minute an agent is at work: the limits come with what was used by then.
        .onChange(of: model.stamp, initial: true) { if reads { model.readCosts() } }
        .onChange(of: app.latest(LimitsEvent.self)?.usage) { if reads { model.readCosts(after: 60) } }
        .onChange(of: model.openPRs) { old, _ in if reads { model.openPRsChanged(from: old) } }
        .onAppear { model.follow(model.cards) }
        .onChange(of: model.cards.map(\.id)) { model.follow(model.cards) }
        .onDisappear { model.stop() }
    }

    private func page(_ width: CGFloat) -> some View {
        // What Overview told by itself is news here, unless its chat is open on the page.
        let told = model.told(beside: app.workbench.chatOnPage).map { [$0] } ?? []
        let cards = model.cards, desk = OverviewDesk(cards + told, app: app, since: model.today)
        let beside = width >= TextSize.of(Self.beside), work = beside ? TextSize.of(WorkPanel.width) : 0
        let stage = Stage(
            app: app, model: model, place: place, desk: desk, costs: model.costs(with: cards),
            wide: width - work >= TextSize.of(Self.wide), beside: beside)
        let panel = WorkPanel(stage: stage), isFirst = place.page == .manager && TalkPage.isFirst(stage)
        return HStack(spacing: 0) {
            if beside || !place.showsWork {
                OverviewStage(stage: stage, field: field, page: place.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // Before anything was said and with nobody at work there is only the field.
                if beside, !isFirst || !panel.isEmpty { panel.frame(width: work) }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    WayBack(back: stage.back).padding(.horizontal, Metrics.pageInset)
                        .frame(height: TextSize.of(TalkPage.head))
                    panel
                }
            }
        }
        .onChange(of: place.page, initial: true) { place.answers.moved = Date() }
        .onChange(of: stage.asks(on: place.page).map(\.question)) { place.answers.moved = Date() }
        .onChange(of: desk.needs.map(\.question)) { place.answers.keep(desk.needs) }
        .onChange(of: app.trees.filter { $0.state != .stopped }.map(\.id) + app.sessions.map(\.id)) { old, now in
            place.leave(Set(old).subtracting(now))
        }
    }
}

/// What stands beside the work.
struct OverviewStage: View {
    let stage: Stage, field: OverviewField?, page: OverviewPlace.Page

    var body: some View {
        switch page {
        case .merges: MergeStage(stage: stage)
        case .today, .week: OverviewDays(stage: stage)
        case .helpers: OverviewHelpers(stage: stage)
        case .project(let id):
            if let project = stage.app.repo(id) { ProjectStage(stage: stage, project: project).id(id) } else { manager }
        case .chat:
            if let manager = stage.app.workbench.overviewChat {
                ManagerChat(stage: stage, chat: manager)
            } else {
                manager
            }
        case .manager, .goal, .task, .lone:
            if let subject = TalkSubject(page, stage.app) {
                TalkPage(stage: stage, page: page, subject: subject, field: field)
            } else {
                manager   // it is gone: stopped, over for two weeks, or its project left Kelp
            }
        }
    }

    private var manager: some View {
        TalkPage(
            stage: stage, page: .manager, subject: .manager(stage.app.workbench.overviewChat), field: field)
    }
}

extension View {
    /// In the page's column, in its middle.
    func inColumn() -> some View {
        frame(maxWidth: TextSize.of(OverviewView.column), alignment: .leading)
            .padding(.horizontal, Metrics.pageInset).frame(maxWidth: .infinity)
    }
}
