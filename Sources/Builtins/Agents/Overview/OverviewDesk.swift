import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the list shows, each chat and goal in one place.
@MainActor
struct OverviewDesk {
    /// What waits for the user, the longest wait first.
    let needs: [OverviewNeed]
    /// The goals at work or being planned, and the chats at work that are at no goal's task. A task that builds on
    /// nothing stands by itself, so its chat is among those.
    let goals: [TaskTree], singles: [OverviewCard]
    /// What is at work beside the goals: those chats, the tasks said OK to that no agent has begun yet, and those whose
    /// draft the manager has the user's words about.
    let works: [OverviewWork]
    /// Those last ones, by goal and task.
    private let passedOn: Set<String>
    /// The goals the user keeps for later.
    let kept: [TaskTree]
    /// The goals whose last task was merged today, and the chats that finished today.
    let ended: [TaskTree], finished: [OverviewCard]
    /// The goals whose agent is still at their tasks.
    let planned: Set<String>
    /// What the manager found right, project by project.
    let lines: [MergeLine]

    init(_ cards: [OverviewCard], app: AppModel, since: Date, now: Date = Date()) {
        let manager = app.workbench.overviewChat, trees = app.trees.filter { $0.state != .stopped }
        needs = OverviewNeed.all(app, now: now)
        lines = MergeLine.all(app)
        let planned = Set(trees.filter { $0.isPlanned(in: manager, now: now) }.map(\.id))
        self.planned = planned
        kept = trees.filter { $0.state == .later }
        func waitsForItsTurn(_ task: TreeTask) -> Bool {
            task.allowed && (task.state == .planned || task.state == .working && task.chat == nil)
        }
        // One that waits for the user and has nobody at work stands under Needs You alone.
        goals = trees.filter { tree in
            !tree.state.isOver && tree.state != .later && (!tree.isList || tree.state == .draft)
                && (planned.contains(tree.id) || tree.asks(in: manager, now: now) == nil
                    || tree.tasks.contains(where: \.isAtWork))
        }
        ended = trees.filter { $0.state == .done && !$0.isList && ($0.changed ?? $0.made) >= since }
        // One that asks or failed is among the needs, and a task's chat under its goal: at work while the task is, done
        // with it. One whose task was taken out, or whose goal ended on another day, is on its own.
        let shown = trees.filter { !$0.state.isOver && !$0.isList } + ended
        func chats(_ such: (TreeTask) -> Bool) -> Set<String> {
            Set(shown.flatMap(\.tasks).filter(such).compactMap { app.chat(of: $0)?.id })
        }
        let atTasks = chats(\.isAtWork), tasks = chats { $0.state != .dropped }
        // One that drew a draft or got stuck hasn't finished: it is among the needs, or the manager is at it.
        let drawn = Set(
            trees.flatMap(\.tasks).filter { [.drafted, .stuck].contains($0.state) }.compactMap { app.chat(of: $0)?.id })
        let rest = cards.filter {
            ![.waiting, .error].contains($0.session.shownStatus) && !drawn.contains($0.session.id)
        }
        // A task that stands by itself is at work until it is merged, also between its chat's turns.
        let alone = Set(
            trees.filter { $0.isList && !$0.state.isOver }.flatMap(\.tasks).filter(\.isAtWork)
                .compactMap { app.chat(of: $0)?.id })
        func works(_ s: Session) -> Bool {
            s.shownStatus == .working || s.limitHit != nil && s.continueAt != nil || s.followed || alone.contains(s.id)
        }
        let singles = rest.filter { works($0.session) && !atTasks.contains($0.session.id) }
        self.singles = singles
        let passed = trees.filter { !$0.state.isOver }.flatMap { tree in
            tree.tasks.filter { task in
                task.state == .stuck && tree.isPlanned(in: manager, now: now)
                    || task.state == .drafted && !tree.asksDraft(task, in: manager, now: now)
                        && tree.question(holding: task) == nil
            }.map {
                OverviewWork(session: app.chat(of: $0), tree: tree, task: $0, isPassedOn: true)
            }
        }
        passedOn = Set(passed.map(\.id))
        let atWork =
            singles.map { card in
                let at = trees.lazy.filter { $0.isList && !$0.state.isOver }.compactMap { tree in
                    tree.tasks.first { !$0.state.isOver && app.chat(of: $0)?.id == card.session.id }.map { (tree, $0) }
                }.first
                return OverviewWork(session: card.session, tree: at?.0, task: at?.1, place: card.project)
            } + passed.filter { $0.tree?.isList == true }
            + trees.filter { $0.isList && !$0.state.isOver }.flatMap { tree in
                tree.tasks.filter(waitsForItsTurn).map {
                    OverviewWork(tree: tree, task: $0)
                }
            }
        // In the order they began, so a row keeps its place while its agent goes from one thing to the next.
        self.works = atWork.sorted {
            ($0.session?.createdAt ?? .distantFuture) < ($1.session?.createdAt ?? .distantFuture)
        }
        // Not looked at yet first, then the latest. A chat that only stood by today, neither working nor with news,
        // isn't one that finished. A task's chat that was put away has no row elsewhere, so it is here to bring back.
        finished = rest.filter {
            !works($0.session) && !tasks.contains($0.session.id) && ($0.worked || $0.session.shownStatus == .done)
                || Self.isPutAway($0.session, app)
        }.sorted {
            ($0.session.isNews ? 1 : 0, $0.since) > ($1.session.isNews ? 1 : 0, $1.since)
        }
    }

    /// The tasks of a goal that somebody is at.
    func works(of tree: TaskTree, _ app: AppModel) -> [OverviewWork] {
        guard !tree.state.isOver else { return [] }
        return tree.tasks.map { task in
            OverviewWork(
                session: app.chat(of: task), tree: tree, task: task,
                isPassedOn: passedOn.contains("\(tree.id)/\(task.id)"))
        }.filter { $0.isPassedOn || $0.task?.isAtWork == true }
    }

    /// Whether a finished chat of a goal's task was put away with its workspace.
    static func isPutAway(_ chat: Session, _ app: AppModel) -> Bool {
        chat.landed != nil && chat.worktreeId != nil && app.worktree(chat.worktreeId)?.archived != false
    }

    /// Opens a goal's chat, with its workspace brought back first when it was put away.
    static func open(_ chat: Session, _ app: AppModel) async {
        if isPutAway(chat, app), let id = chat.worktreeId, await app.call(WorktreeUnarchive(id: id)) == nil { return }
        app.workbench.focus(session: chat.id)
    }
}

/// The answers given in the list.
@MainActor @Observable
final class OverviewAnswers {
    /// When another question last came up. A click right after was meant for the one before, so it answers
    /// nothing, as on the strip's card (`StripCard.arming`).
    @ObservationIgnored var moved = Date()
    /// The questions answered, which aren't in the list while their agent hasn't moved on.
    private var answered: Set<String> = []

    func sent(_ need: OverviewNeed) -> Bool { answered.contains(need.question) }
    /// Forgets the answers whose question is gone: asked again in the same words, it can be answered again.
    func keep(_ needs: [OverviewNeed]) { answered.formIntersection(needs.map(\.question)) }
    /// Whether what is open has stood there long enough to be what a click is for.
    func stands(_ now: Date = Date()) -> Bool { now.timeIntervalSince(moved) >= StripCard.arming }

    /// Does what the user chose, once, and says whether it began. One that couldn't be done can be answered again, and
    /// a chat then opens (it was answered in its terminal, or asks something else by now). `confirmed` is an answer the
    /// user was asked about on a sheet, whatever came up under it.
    @discardableResult
    func act(
        _ need: OverviewNeed, app: AppModel, confirmed: Bool = false, now: Date = Date(),
        _ work: @escaping @MainActor () async -> Bool
    ) -> Bool {
        guard !sent(need), confirmed || stands(now) else { return false }
        answered.insert(need.question)
        Task {
            guard await !work() else { return }
            answered.remove(need.question)
            if case .chat(let chat) = need { app.workbench.focus(session: chat.id) }
        }
        return true
    }
}
