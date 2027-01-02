import Core
import Foundation

/// One thing that waits for the user in Agents Overview: its page lists them under Needs You, and its row in the
/// sidebar counts them.
package enum OverviewNeed: Identifiable, Equatable {
    /// A goal whose plan, question or stuck task is the user's.
    case goal(TaskTree, TaskTree.Ask)
    /// A task whose draft is to be looked at.
    case draft(TaskTree, TreeTask)
    /// A chat that asks, failed, stands at its plan's limit, or has a pull request to merge.
    case chat(Session)

    package var id: String {
        switch self {
        case .goal(let tree, _): tree.id
        case .draft(let tree, let task): "\(tree.id)/\(task.id)"
        case .chat(let chat): chat.id
        }
    }
    /// Tasks made of what the user wrote, which build on nothing: they are looked at where they were asked for.
    package var isNewTasks: Bool {
        if case .goal(let tree, .plan) = self { tree.isList && tree.openQuestions.isEmpty } else { false }
    }
    package var since: Date {
        switch self {
        case .goal(let tree, _): tree.changed ?? tree.made
        case .draft(let tree, let task): task.draft?.made ?? tree.made
        case .chat(let chat): chat.followAsks ? chat.follow?.since ?? chat.since : chat.since
        }
    }
    /// Tells this question from the next one of the same chat or goal, which may ask the same words again. A plan its
    /// agent was told to make again is a new question, even when nothing in it changed.
    package var question: String {
        switch self {
        case .goal(let tree, let ask):
            "\(tree.id)|\(tree.revision)|\((tree.asked ?? tree.made).timeIntervalSince1970)|\(ask)"
        case .draft: "\(id)|\(since.timeIntervalSince1970)"
        case .chat(let chat):
            "\(chat.id)|\(chat.followAsks ? chat.follow?.head ?? "" : chat.summary)|\(chat.since.timeIntervalSince1970)"
        }
    }

    /// All of them, the longest wait first. A chat that failed at a goal's task is not among them: the goal's agent
    /// looks into it, and if that changes nothing the goal itself asks.
    @MainActor package static func all(_ app: AppModel, now: Date = Date()) -> [OverviewNeed] {
        let manager = app.workbench.overviewChat, trees = app.trees
        let stuck = trees.filter { !$0.state.isOver }.flatMap(\.tasks).filter { $0.state == .stuck }
        let failed = Set(stuck.compactMap { app.chat(of: $0)?.id })
        let goals = trees.compactMap { tree in tree.asks(in: manager, now: now).map { goal(tree, $0) } }
        let drafts = trees.flatMap { tree in
            tree.tasks.filter { tree.asksDraft($0, in: manager, now: now) }.map { draft(tree, $0) }
        }
        let chats = Session.needingYou(app).filter {
            $0.shownStatus == .waiting || $0.shownStatus == .error && !failed.contains($0.id)
        }
        return (goals + drafts + chats.map(chat)).sorted { ($0.since, $0.id) < ($1.since, $1.id) }
    }
}

extension AppModel {
    /// The goals Agents Overview's agent manages, the newest first.
    package var trees: [TaskTree] { latest(TreesEvent.self)?.trees ?? [] }
    /// What it suggests to do next.
    package var ideas: [OverviewIdea] { latest(OverviewIdeasEvent.self)?.ideas ?? [] }

    /// Whether what `chat` drew waits for the user, as its question would.
    @_spi(Window) public func waitsWithDraft(_ chat: Session) -> Bool {
        trees.contains { tree in
            tree.tasks.contains {
                tree.asksDraft($0, in: workbench.overviewChat) && self.chat(of: $0)?.id == chat.id
            }
        }
    }

    /// The chat at a goal's task. A restart goes on in a new one, which knows the old one's id.
    package func chat(of task: TreeTask) -> Session? {
        guard let id = task.chat else { return nil }
        return sessions.last { $0.status != .exited && $0.goes(by: id) } ?? session(id)
    }
}
