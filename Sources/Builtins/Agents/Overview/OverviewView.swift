import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The "overview:" screen (Window › Agents Overview), which belongs to no project. One thing at a time is on its
/// stage: the question that waits longest for the user, or a goal, or the day. Beside it the lists say what else needs
/// them, who is at work, what comes later and what is done (`OverviewLists`), and under both stands the agent that
/// manages the goals (`OverviewStrip`). In a narrow page the lists follow the stage, and the chat has it to itself.
struct OverviewView: View {
    static let wide: CGFloat = 860
    let app: AppModel
    /// Where what needs doing is typed, while it can be used here (`OverviewTab.talksHere`).
    let field: OverviewField?
    @State private var model: OverviewModel
    @State private var answers = OverviewAnswers()
    /// What is on the stage.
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
        // What Overview told by itself is news here, unless its chat is open beside the page.
        let told = model.told(beside: app.workbench.chatOnPage).map { [$0] } ?? []
        let cards = model.cards, desk = OverviewDesk(cards + told, app: app, since: model.today)
        let at = place.stop(in: desk.needs, done: answers.sent), need = at.map { desk.needs[$0] }
        let shown: String? =
            switch place.page {
            case .desk: need?.id
            case .chat: desk.needs.first(where: \.isNewTasks)?.id
            case .goal(let id): id
            case .task, .merges, .today, .week, .helpers, .project: nil
            }
        var stage = Stage(
            app: app, model: model, place: place, answers: answers, desk: desk, costs: model.costs(with: cards),
            wide: wide)
        let lists = OverviewLists(stage: stage, field: field, shown: shown)
            .animation(
                Motion.reduced ? nil : .easeOut(duration: Motion.appear),
                value: desk.needs.map(\.id) + (desk.goals + desk.ended).map(\.id)
                    + (desk.singles + desk.finished).map(\.id))
        if !wide {
            stage.below = AnyView(
                VStack(spacing: 0) {
                    Divider()
                    lists
                })
        }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                OverviewStage(stage: stage, need: need)
                if wide {
                    Divider()
                    ScrollView { lists }.frame(width: TextSize.of(OverviewLists.column))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            Divider()
            OverviewStrip(stage: stage)
        }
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

/// What is on the stage now.
struct OverviewStage: View {
    let stage: Stage, need: OverviewNeed?

    var body: some View {
        switch stage.place.page {
        case .goal(let id):
            if let tree = stage.app.trees.first(where: { $0.id == id && $0.state != .stopped }) {
                GoalWork(stage: stage, tree: tree).id(id)
            } else {
                question   // it is gone: stopped, or over for two weeks
            }
        case .task(let id, let task):
            if let tree = stage.app.trees.first(where: { $0.id == id && $0.state != .stopped }), let task = tree[task],
                task.state != .dropped
            {
                TaskStage(stage: stage, tree: tree, task: task).id("\(id)/\(task.id)")
            } else {
                question
            }
        case .merges: MergeStage(stage: stage)
        case .today, .week: OverviewDays(stage: stage)
        case .helpers: OverviewHelpers(stage: stage)
        case .project(let id):
            if let project = stage.app.repo(id) {
                ProjectStage(stage: stage, project: project).id(id)
            } else {
                question   // it left Kelp
            }
        case .chat:
            if let manager = stage.app.workbench.overviewChat {
                ManagerChat(stage: stage, chat: manager)
            } else {
                question
            }
        case .desk:
            // New tasks stand in the chat they came from.
            if let need, need.isNewTasks, let manager = stage.app.workbench.overviewChat, ChatViews.draws(manager) {
                ManagerChat(stage: stage, chat: manager)
            } else {
                question
            }
        }
    }

    @ViewBuilder private var question: some View {
        if let need {
            Group {
                switch need {
                case .goal(let tree, let ask): GoalAsks(stage: stage, need: need, tree: tree, ask: ask)
                case .draft(let tree, let task): DraftAsks(stage: stage, need: need, tree: tree, task: task)
                case .chat(let chat) where chat.stoppedAtLimit: ChatAtLimit(stage: stage, need: need, session: chat)
                case .chat(let chat):
                    if chat.followAsks, let follow = chat.follow {
                        ChatToMerge(stage: stage, need: need, session: chat, follow: follow)
                    } else {
                        ChatAsks(stage: stage, need: need, session: chat)
                    }
                }
            }
            .id(need.id)   // another question begins at its top, with nothing typed for the last one
        } else {
            quiet
        }
    }

    /// Nothing waits: that is said, and who is at work.
    @ViewBuilder private var quiet: some View {
        let title =
            stage.desk.needs.isEmpty
            ? String(localized: "Nothing Is Waiting for You") : String(localized: "Nothing Else Is Waiting for You")
        if let below = stage.below {
            ScrollView {
                VStack(spacing: 0) {
                    EmptyState(title, symbol: "rectangle.3.group", lifted: false) { Text(verbatim: work) }
                        .padding(.vertical, Metrics.emptyLift)
                    below
                }
            }
        } else {
            EmptyState(title, symbol: "rectangle.3.group") { Text(verbatim: work) }
        }
    }
    private var work: String {
        if !stage.desk.needs.isEmpty { return String(localized: "What you left for later stays under Needs You.") }
        let count = stage.desk.atWork
        return count > 0
            ? String(localized: "\(count) agents are at work. What needs you comes up here by itself.")
            : String(localized: "No agent is at work either.")
    }
}
