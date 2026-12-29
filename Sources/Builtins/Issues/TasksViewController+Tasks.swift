import AppKit
import Core
import DesignKit
import KelpKit

/// What the rows ask of their project, each worked out once until what it comes from changes: every row went through
/// all of the project's workspaces, chats and tasks.
@MainActor
struct ProjectLinks {
    /// Where in `AppModel.worktrees` the workspaces on each branch are.
    let folders = Kept<[Worktree], [String: [Int]]>()
    /// The live agents in each workspace.
    let agents = Kept<[Session], [String: [Session]]>()
    /// The first task of each issue, by its link, and of each branch its chats work on.
    let tasks = Kept<Values<[TaskPage], [Session], [Worktree]>, (issue: [String: TaskRow], branch: [String: TaskRow])>()
}

/// The thread between an issue, its task and its pull request: an issue that knows it is a task, and a pull request
/// that knows the task its branch's chat worked on. The tasks themselves are listed in the Tasks tab.
extension TasksViewController {
    /// The project's task pages, as its watch last read them. (`tasksWatch` keeps them read while the panel is built.)
    var taskPages: [TaskPage] { repoId.flatMap { app.latest(TasksEvent.self, $0)?.pages } ?? [] }

    private var projectTasks: (issue: [String: TaskRow], branch: [String: TaskRow]) {
        let pages = taskPages
        return links.tasks.value(from: Values(pages, app.sessions, app.worktrees)) {
            var issues: [String: TaskRow] = [:], branches: [String: TaskRow] = [:]
            for row in TaskViews.rows([(repoId ?? "", pages)], session: app.session) {
                if let issue = row.task.issue, issues[issue] == nil { issues[issue] = row }
                for chat in row.task.chats ?? [] {
                    guard let branch = app.worktree(app.session(chat)?.worktreeId)?.branch else { continue }
                    if branches[branch] == nil { branches[branch] = row }
                }
            }
            return (issues, branches)
        }
    }

    /// The task line of an issue, by its link.
    func task(issue url: String) -> TaskRow? { projectTasks.issue[url] }

    /// The task whose chat worked on `branch` (a pull request's head).
    func task(branch: String) -> TaskRow? { projectTasks.branch[branch] }

    /// Whether a workspace was made for `issue`.
    func isInWork(_ issue: GitHub.Issue) -> Bool {
        let number = "#\(issue.number)"
        return app.worktrees.contains { $0.repoId == repoId && $0.issue == number && !$0.archived }
    }

    /// The pull request's folder (`PRWork.worktree`), looked for among the workspaces on its branches alone.
    func folder(of pr: GitHub.PullRequest) -> Worktree? {
        guard let repoId else { return nil }
        let work = PRWork(app: app, repoId: repoId, pr: pr), all = app.worktrees
        let on = links.folders.value(from: all) { Dictionary(grouping: all.indices) { all[$0].branch } }
        let places = (on[work.fetchedBranch] ?? []) + (on[pr.headRefName] ?? [])
        return work.worktree(among: places.sorted().lazy.map { all[$0] })
    }

    /// The agents on `pr`: the chats in its folder (`PRChats`).
    func chats(on pr: GitHub.PullRequest) -> [Session] {
        guard let folder = folder(of: pr) else { return [] }
        let all = app.sessions
        let live = links.agents.value(from: all) {
            Dictionary(grouping: all.filter(PRChats.isLive)) { $0.worktreeId ?? "" }
        }
        return PRChats.pressing(live[folder.id] ?? [])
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
