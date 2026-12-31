import Core
import KelpKit

// What the manager does with the tasks' pull requests, as the page of merges, the lists and a task's own page tell it.

/// A task whose pull request the manager has.
struct MergeTask: Identifiable {
    let tree: TaskTree, task: TreeTask
    var id: String { "\(tree.id)/\(task.id)" }
    var project: String { tree.project(of: task) }
}

/// The pull requests of a project that the manager found right: those that go in now, and those after them.
struct MergeLine: Identifiable {
    let project: String, now: [MergeTask], next: [MergeTask]
    var id: String { project }
    /// Whether one test run is for all that go in now.
    var isTogether: Bool { now.first?.task.check?.joint != nil }

    /// The line of each project that has one, by the project's place in the sidebar.
    @MainActor static func all(_ app: AppModel) -> [MergeLine] {
        let tasks = app.trees.filter { !$0.state.isOver }.flatMap { tree in
            tree.tasks.filter(\.isInLine).map { MergeTask(tree: tree, task: $0) }
        }
        return app.repos.compactMap { repo in
            let line = tasks.filter { $0.project == repo.id }.sorted {
                ($0.task.check?.at ?? .distantFuture) < ($1.task.check?.at ?? .distantFuture)
            }
            guard let first = line.first else { return nil }
            let joint = line.filter { $0.task.check?.joint != nil }, now = joint.isEmpty ? [first] : joint
            return MergeLine(
                project: repo.id, now: now, next: line.filter { one in !now.contains { $0.id == one.id } })
        }
    }

    /// The number of the one that goes in now whose lines `one` changes too.
    func holds(_ one: MergeTask) -> Int? {
        one.task.check?.after.flatMap { after in now.contains { $0.task.number == after } ? after : nil }
    }
}

extension TreeTask {
    /// Where its pull request is with the manager, in a word or two for a list: "Merging".
    func merging(in lines: [MergeLine]) -> String {
        guard isInLine else { return String(localized: "The manager checks it") }
        let isNext = lines.contains { $0.next.contains { $0.task.id == id && $0.task.number == number } }
        return isNext ? String(localized: "Merges next") : String(localized: "Merging")
    }
}

extension Stage {
    /// How far the merge of a chat's task is, and what a click on its row shows: the line it stands in, or the task's
    /// own page while the manager looks at it. Nil for a chat with no such task.
    func merge(_ chat: Session?) -> AtWorkRow.Merge? {
        guard let chat else { return nil }
        for tree in app.trees {
            for task in tree.tasks where task.state == .merging && app.chat(of: task)?.id == chat.id {
                let page = task.isInLine ? OverviewPlace.Page.merges : .task(tree.id, task.id)
                return (task.merging(in: desk.lines), { [place] in place.show(page) })
            }
        }
        return nil
    }
}
