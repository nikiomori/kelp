import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// What the person does to a task from any list (the Tasks tab, the Issues panel's Tasks source): tick it, give it up,
/// take an agent's proposal, open its page at its line, or hand it to an agent. Each change goes to the daemon, which
/// writes the line; the lists follow the project's watch (`WatchTopic.tasks`).
@MainActor
enum TaskActions {
    /// The agent the last task went to, offered first next time (the window's state); the one ⌘N starts until then.
    static let lastAgentKey = "tasks.lastAgent"
    static func lastAgent(_ app: AppModel) -> String {
        let last = app.uiState[lastAgentKey]?.string
        return app.catalog.installed.contains { $0.id == last && Session.isAgent($0.id) }
            ? last ?? app.catalog.defaultAgent : app.catalog.defaultAgent
    }

    /// Sets the person's decision. Giving up a task whose agent still works asks whether to stop the agent too: the
    /// task is cancelled either way, and the chats stay.
    static func set(_ app: AppModel, _ row: TaskRow, _ state: TaskState) {
        let live = (row.task.chats ?? []).compactMap(app.session).filter {
            $0.status == .working || $0.status == .waiting
        }
        Task {
            if state == .cancelled, !live.isEmpty,
                await confirm(
                    String(localized: "Stop the task’s agent too?"),
                    detail: String(
                        localized:
                            "The task is cancelled either way. Conversations can be resumed from Session History."),
                    action: String(localized: "Stop Agent"), cancel: String(localized: "Keep It Working"),
                    destructive: true)
            {
                for chat in live { await app.call(SessionKill(id: chat.id)) }
            }
            _ = await app.call(TaskChange(path: row.page.path, task: TaskRef(row.task), state: state))
        }
    }
    /// The box's click: done, or open again.
    static func toggle(_ app: AppModel, _ row: TaskRow) {
        if row.task.proposed == true { return take(app, row) }
        set(app, row, row.task.state == .open ? .done : .open)
    }
    static func take(_ app: AppModel, _ row: TaskRow) { take(app, [row]) }
    /// Takes the agent's proposals `rows` (a group's Take All).
    static func take(_ app: AppModel, _ rows: [TaskRow]) {
        Task {
            for row in rows {
                _ = await app.call(TaskChange(path: row.page.path, task: TaskRef(row.task), accept: true))
            }
        }
    }
    /// Whether the person can take the line off its page: a proposal, or a task no chat was started on.
    static func removable(_ row: TaskRow) -> Bool { row.task.proposed == true || (row.task.chats ?? []).isEmpty }
    /// Takes the lines off their pages once the person says so: a removal has no Undo. `question` names what goes,
    /// the task's title when nil. Returns false when the person keeps them.
    @discardableResult
    static func remove(_ app: AppModel, _ rows: [TaskRow], question: String? = nil) async -> Bool {
        guard let first = rows.first,
            await confirm(
                question ?? String(localized: "Remove “\(first.task.title)”?"),
                detail: String(localized: "This can’t be undone."), action: String(localized: "Remove"),
                destructive: true)
        else { return false }
        // From the bottom up: a line with no id is named by its number, which a line removed above it would change.
        for row in rows.sorted(by: { $0.task.line > $1.task.line }) {
            _ = await app.call(TaskChange(path: row.page.path, task: TaskRef(row.task), remove: true))
        }
        return true
    }

    /// Takes the task, with its chats, under `heading` of the page `path`.
    static func move(_ app: AppModel, _ row: TaskRow, to path: String, under heading: String?) {
        Task {
            _ = await app.call(
                TaskChange(
                    path: row.page.path, task: TaskRef(row.task), move: path, under: heading, names: .localized))
        }
    }

    /// A new group's name until the person gives it one: today's date, "Dec 20".
    static var today: String { Date().formatted(.dateTime.month(.abbreviated).day()) }

    /// ⌥⌘G: the chosen lines of one project become a group named by the person, a page of its own they move to.
    static func group(_ app: AppModel, _ rows: [TaskRow]) {
        guard let repo = rows.first?.repo, rows.count > 1, rows.allSatisfy({ $0.repo == repo }) else {
            return NSSound.beep()
        }
        Task {
            guard
                let name = await prompt(
                    String(localized: "Make a Group of \(rows.count) Tasks"),
                    String(
                        localized: "The group is a page of its own, for its notes and its files, the tasks under it."),
                    initial: today,
                    action: String(localized: "Make Group")),
                !name.trimmingCharacters(in: .whitespaces).isEmpty
            else { return }
            await makeGroup(app, rows, named: name)
        }
    }
    /// Makes the group `name` of the project's `rows`, which move under its heading with their chats. Returns its page.
    @discardableResult
    static func makeGroup(_ app: AppModel, _ rows: [TaskRow], named name: String) async -> TaskPage? {
        guard let repo = rows.first?.repo else { return nil }
        let heading = TaskListNames.localized.title
        guard let page = await app.call(TaskGroup(repoId: repo, title: name, lines: [], heading: heading)) else {
            return nil
        }
        // Every line gets its id before the first one moves: a line with none is named by its number, which changes
        // once a line above it is gone.
        var moving: [(path: String, task: TaskRef)] = []
        for row in withoutOwnSteps(rows) {
            var task = row.task
            if task.id == nil {
                guard let named = await app.call(TaskChange(path: row.page.path, task: TaskRef(task))) ?? nil else {
                    continue
                }
                task = named
            }
            moving.append((row.page.path, TaskRef(task)))
        }
        for (path, task) in moving {
            _ = await app.call(TaskChange(path: path, task: task, move: page.path, under: heading))
        }
        return page
    }
    /// `rows` without the steps of a task that is among them too: they move with it.
    /// Limit: a step is told by its depth alone, so one cut off from its task by a paragraph stays on its page.
    static func withoutOwnSteps(_ rows: [TaskRow]) -> [TaskRow] {
        rows.filter { row in
            var depth = row.task.depth
            for above in row.page.tasks.reversed()
            where above.line < row.task.line && above.depth < depth && above.section == row.task.section {
                if rows.contains(where: { $0.page.path == row.page.path && $0.task.line == above.line }) {
                    return false
                }
                depth = above.depth
            }
            return true
        }
    }

    /// Keeps the files `paths` with the task `row`, which grows a page for them if it has none.
    static func attach(_ app: AppModel, to row: TaskRow, _ paths: [String]) {
        Task {
            _ = await app.call(
                TaskAttach(
                    path: row.page.path, task: TaskRef(row.task), files: paths, grow: String(localized: "Plan"),
                    goalLabel: String(localized: "Done when")))
        }
    }
    /// Keeps the files `paths` with the page `path` (a group's).
    static func attach(_ app: AppModel, toPage path: String, _ paths: [String]) {
        Task { _ = await app.call(TaskAttach(path: path, files: paths)) }
    }

    /// The places a task can move to in its project: the list's headings, then the pages tasks grew into.
    static func places(_ app: AppModel, _ row: TaskRow) -> [(title: String, path: String, under: String?)] {
        let pages = app.latest(TasksEvent.self, row.repo)?.pages ?? []
        let list = pages.first { $0.isList == true }
        let headings = (list?.sections ?? []).map { (title: $0, path: list?.path ?? "", under: Optional($0)) }
        let grown = pages.filter { $0.isList != true && $0.path != row.page.path }.map {
            (title: $0.title, path: $0.path, under: String?.none)
        }
        return (headings + grown).filter { !($0.path == row.page.path && $0.under == row.task.section) }
    }

    /// The task's page in a tab of its own (`TaskPageTab`).
    static func open(_ app: AppModel, _ row: TaskRow) { app.workbench.open(TaskPageTab.uri(.task(row.id))) }

    /// The Markdown the task is written in: the page it grew into, or the page it is on, at its line.
    static func showMarkdown(_ app: AppModel, _ row: TaskRow) {
        if let path = row.grownPage {
            app.workbench.open(TabURI.file(path))
        } else {
            app.workbench.open(TabURI.file(row.page.path, line: row.task.line))
        }
    }

    /// Starts `agent` (the last one used when nil) on the task in its project's own screen, and links the chat to the
    /// line, which gets an id first if it has none. `plan` starts Claude Code in its plan mode: it writes the plan and
    /// asks, and changes no code.
    /// With `branch`, it starts in a new branch of that name, in its own folder, as ⌃⌘N makes one.
    static func run(
        _ app: AppModel, _ row: TaskRow, agent: String? = nil, plan: Bool = false, branch: String? = nil
    ) {
        let agent = agent ?? lastAgent(app)
        Task { _ = await app.uiState.save(lastAgentKey, .string(agent)) }
        Task {
            guard let line = await app.call(TaskChange(path: row.page.path, task: TaskRef(row.task))) ?? nil,
                let id = line.id
            else { return }
            if let branch {
                guard let made = await app.call(WorktreeCreate(repoId: row.repo, branch: branch)) else { return }
                app.workbench.show(workspace: made.worktree.id)
                if made.setupNeedsTrust == true { await KelpFile(app: app).setup(made.worktree.id, pullRequest: nil) }
            } else if app.worktree(app.workbench.workspaceId)?.repoId != row.repo, let screen = screen(app, row.repo) {
                app.workbench.show(workspace: screen)
            }
            guard let starter = app.workbench.starter else { return NSSound.beep() }
            let path = row.page.path
            // A grown page's "Done when" is the chat's goal: Claude Code's /goal, which Kelp follows; others read it.
            let pages = app.latest(TasksEvent.self, row.repo)?.pages ?? []
            let grown = row.grown(in: pages)
            let group = row.page.group == true ? path : nil
            // A task from an issue carries someone else's words: the brief waits on the line for the person's Return.
            starter.newAgent(
                agent,
                prompt: TaskLines.brief(
                    line, page: path, goal: grown?.goal, slash: agent == Session.claudeAgent, group: group,
                    files: grown?.filePaths ?? [], notes: grown?.notes, steps: grown?.tasks ?? []),
                draft: line.issue != nil, env: ["KELP_TASK": id],
                args: plan && agent == Session.claudeAgent ? ["--permission-mode", "plan"] : nil
            ) { session in
                Task { _ = await app.call(TaskChange(path: path, task: TaskRef(id: id), chat: session.id)) }
            }
        }
    }

    /// "In a New Branch…": asks the branch's name (the task's words, as a branch is named) and starts the last agent
    /// there.
    static func runInBranch(_ app: AppModel, _ row: TaskRow) {
        Task {
            let words = row.task.title.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(6)
            guard
                let branch = await prompt(
                    String(localized: "Start in a New Branch"),
                    String(localized: "The agent works on the task in a branch of its own, in its own folder."),
                    initial: words.joined(separator: "-"), action: String(localized: "Start")),
                !branch.trimmingCharacters(in: .whitespaces).isEmpty
            else { return }
            run(app, row, branch: branch.trimmingCharacters(in: .whitespaces))
        }
    }

    /// The project's own screen: its oldest workspace, on the project's folder.
    static func screen(_ app: AppModel, _ repo: String) -> String? {
        let path = app.repo(repo)?.path
        return app.worktrees.first { $0.repoId == repo && $0.path == path && !$0.archived }?.id
    }

    /// The task's menu, the same in every list.
    static func fill(_ menu: NSMenu, _ app: AppModel, _ row: TaskRow) {
        let isOpen = row.task.state == .open
        if row.task.proposed == true {
            menu.add(String(localized: "Take Task")) { take(app, row) }
            menu.add(String(localized: "Remove")) { Task { await remove(app, [row]) } }
            menu.addItem(.separator())
        }
        if isOpen {
            let last = lastAgent(app)
            menu.add(String(localized: "Do with \(app.catalog.name(last))")) { run(app, row, agent: last) }
            let others = app.catalog.installed.filter { Session.isAgent($0.id) && $0.id != last }
            if !others.isEmpty {
                let sub = NSMenu()
                for agent in others {
                    sub.add(String(localized: "Do with \(agent.name)")) { run(app, row, agent: agent.id) }
                }
                menu.add(String(localized: "Do With"), submenu: sub)
            }
            if app.catalog.installed.contains(where: { $0.id == Session.claudeAgent }) {
                menu.add(String(localized: "Plan with Claude")) {
                    run(app, row, agent: Session.claudeAgent, plan: true)
                }
            }
            menu.add(String(localized: "In a New Branch…")) { runInBranch(app, row) }
            menu.addItem(.separator())
        }
        menu.add(String(localized: "Open Page")) { open(app, row) }
        menu.add(String(localized: "Show in Markdown")) { showMarkdown(app, row) }
        let places = places(app, row)
        if isOpen, !places.isEmpty {
            let sub = NSMenu()
            for place in places { sub.add(place.title) { move(app, row, to: place.path, under: place.under) } }
            menu.add(String(localized: "Move To"), submenu: sub)
        }
        let chats = (row.task.chats ?? []).compactMap(app.session)
        for chat in chats {
            menu.add(String(localized: "Open Chat “\(chat.displayTitle)”")) {
                app.workbench.open(TabURI.session(chat.id))
            }
        }
        menu.addItem(.separator())
        menu.add(isOpen ? String(localized: "Mark as Done") : String(localized: "Open Again")) {
            set(app, row, isOpen ? .done : .open)
        }
        if isOpen { menu.add(String(localized: "Cancel Task")) { set(app, row, .cancelled) } }
        if row.task.proposed != true, (row.task.chats ?? []).isEmpty {
            menu.add(String(localized: "Remove")) { Task { await remove(app, [row]) } }
        }
    }

    /// A group's menu, on its heading: its page, and for what an agent proposed, taking it all or removing what's left.
    static func fill(_ menu: NSMenu, _ app: AppModel, _ section: TaskTable.Section) {
        let proposals = section.proposals
        if let page = section.page {
            menu.add(String(localized: "Open Group")) { app.workbench.open(TaskPageTab.uri(.group(page.path))) }
            menu.add(String(localized: "Show in Markdown")) { app.workbench.open(TabURI.file(page.path)) }
        }
        guard !proposals.isEmpty else { return }
        menu.addItem(.separator())
        menu.add(String(localized: "Take All")) { take(app, proposals) }
        menu.add(String(localized: "Remove \(proposals.count) Proposals")) {
            Task { await remove(app, proposals, question: String(localized: "Remove \(proposals.count) proposals?")) }
        }
    }
}
