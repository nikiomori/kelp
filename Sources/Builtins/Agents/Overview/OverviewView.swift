import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The "overview:" screen (Window › Agents Overview), which belongs to no project: one list. At its top is the field
/// for what needs doing, and under it what the manager did last. Then comes what waits for the user, the first of it
/// open, who is at work, what comes later and what is done (`OverviewList`). A goal, the merges, the day and the chat
/// with the manager take the page's place, with a way back.
struct OverviewView: View {
    /// The widest the list and the pages in its place run, and the least that has room for things side by side.
    static let column: CGFloat = 740, wide: CGFloat = 600
    let app: AppModel
    /// Where what needs doing is typed, while it can be used here (`OverviewTab.talksHere`).
    let field: OverviewField?
    @State private var model: OverviewModel
    @State private var answers = OverviewAnswers()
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
            TimelineView(.periodic(from: .now, by: 30)) { _ in page(wide: room.size.width >= Self.wide) }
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

    private func page(wide: Bool) -> some View {
        // What Overview told by itself is news here, unless its chat is open in the page's place.
        let told = model.told(beside: app.workbench.chatOnPage).map { [$0] } ?? []
        let cards = model.cards, desk = OverviewDesk(cards + told, app: app, since: model.today)
        let at = place.stop(in: desk.needs, done: answers.sent), need = at.map { desk.needs[$0] }
        let stage = Stage(
            app: app, model: model, place: place, answers: answers, desk: desk, costs: model.costs(with: cards),
            wide: wide)
        return OverviewStage(stage: stage, field: field, need: need)
            .onChange(of: need?.question) { answers.moved = Date() }
            .onChange(of: place.page) { answers.moved = Date() }
            .onChange(of: [need?.id, at.map(String.init)], initial: true) {
                if let need, let at { place.hold(need, at: at) }
            }
            .onChange(of: desk.needs.map(\.question)) {
                answers.keep(desk.needs)
                place.arrive(desk.needs, done: answers.sent)
            }
            .onChange(of: app.trees.filter { $0.state != .stopped }.map(\.id)) { old, now in
                place.leave(Set(old).subtracting(now))
            }
    }
}

/// The list, or what stands in its place now.
struct OverviewStage: View {
    let stage: Stage, field: OverviewField?
    /// What waits for the user and is open in the list.
    let need: OverviewNeed?

    var body: some View {
        switch stage.place.page {
        case .desk: list
        case .goal(let id):
            if let tree = stage.app.trees.first(where: { $0.id == id && $0.state != .stopped }) {
                GoalWork(stage: stage, tree: tree).id(id)
            } else {
                list   // it is gone: stopped, or over for two weeks
            }
        case .task(let id, let task):
            if let tree = stage.app.trees.first(where: { $0.id == id && $0.state != .stopped }), let task = tree[task],
                task.state != .dropped
            {
                TaskStage(stage: stage, tree: tree, task: task).id("\(id)/\(task.id)")
            } else {
                list
            }
        case .merges: MergeStage(stage: stage)
        case .today, .week: OverviewDays(stage: stage)
        case .helpers: OverviewHelpers(stage: stage)
        case .project(let id):
            if let project = stage.app.repo(id) {
                ProjectStage(stage: stage, project: project).id(id)
            } else {
                list   // it left Kelp
            }
        case .chat:
            if let manager = stage.app.workbench.overviewChat {
                ManagerChat(stage: stage, chat: manager)
            } else {
                list
            }
        }
    }

    private var list: some View {
        ScrollView { OverviewList(stage: stage, field: field, open: need?.id).inColumn() }
    }
}

extension View {
    /// In the page's column, in its middle.
    func inColumn() -> some View {
        frame(maxWidth: TextSize.of(OverviewView.column), alignment: .leading)
            .padding(.horizontal, Metrics.pageInset).frame(maxWidth: .infinity)
    }
}
