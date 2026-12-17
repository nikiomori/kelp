import AppKit
import Core
import DesignKit
import KelpKit

/// The thread between an issue, its task and its pull request: an issue that knows it is a task, and a pull request
/// that knows the task its branch's chat worked on. The tasks themselves are listed in the Tasks tab.
extension TasksViewController {
    /// The project's tasks, and what their chats do: the issues and pull requests that are tasks say so. (`tasksWatch`
    /// keeps the project's tasks read while the panel is built.)
    func followTasks() {
        track(owner: self, now: false) { [weak self] in
            self.map { vc in
                Values(vc.projectTasks.map(\.id), vc.projectTasks.map(\.work), vc.projectTasks.map(\.task))
            }
        } changed: { [weak self] _ in
            self?.table.reloadData()
        }
    }

    /// The project's task lines, with their chats' work, as its watch last read them.
    var projectTasks: [TaskRow] {
        guard let repoId else { return [] }
        let pages = app.latest(TasksEvent.self, repoId)?.pages ?? []
        return TaskViews.rows([(repoId, pages)], session: app.session)
    }

    /// The task line of an issue, by its link.
    func task(issue url: String) -> TaskRow? { projectTasks.first { $0.task.issue == url } }

    /// The task whose chat worked on `branch` (a pull request's head).
    func task(branch: String) -> TaskRow? {
        projectTasks.first { row in
            (row.task.chats ?? []).contains { app.worktree(app.session($0)?.worktreeId)?.branch == branch }
        }
    }

    func addTaskItem(_ menu: NSMenu, title: String, url: String) {
        let item = Self.taskAction(app, known: task(issue: url), repo: repoId, title: title, url: url)
        menu.add(item.title, item.action)
    }

    /// An issue's "Add to Tasks", or "Show in Tasks" when `known` is its task already: a line in the inbox with the
    /// issue's link, its words the issue's title.
    static func taskAction(
        _ app: AppModel, known: TaskRow?, repo: String?, title: String, url: String
    ) -> (title: String, action: @MainActor () -> Void) {
        if let known { return (String(localized: "Show in Tasks"), { app.extensions.all.tasks?.open(known) }) }
        return (
            String(localized: "Add to Tasks"),
            {
                guard let repo else { return }
                Task { _ = await app.call(TaskAdd(repoId: repo, text: title, issue: url, names: .localized)) }
            }
        )
    }

    /// Writes down a chat started from an issue as the issue's task (the line it has, or a new one in the inbox), so
    /// work begun from the panel shows in Tasks at once.
    static func noteStarted(_ app: AppModel, repo: String, title: String, url: String, chat: String) {
        Task { _ = await app.call(TaskAdd(repoId: repo, text: title, issue: url, chat: chat, names: .localized)) }
    }
}
