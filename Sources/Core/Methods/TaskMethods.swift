import Foundation

// The methods behind the Tasks tab, the panel's Tasks source and `kelp task`. A project's tasks are `- [ ]` lines on
// its pages in `.kelp/artifacts` of the project's own folder (never a branch's copy), and the daemon writes those lines
// itself, so the tab, the CLI and agents can't lose each other's change.

/// One page's task lines, as the Tasks tab lists them.
public struct TaskPage: Codable, Equatable, Sendable {
    /// The page's file.
    public var path: String
    /// The page's folder name in `.kelp/artifacts`, and its title.
    public var slug: String, title: String
    /// When the file was last saved, seconds since 1970.
    public var modified: Double?
    public var tasks: [TaskLine]
    /// True for the project's own list (`Tasks · <project>`), where Quick Entry writes.
    public var isList: Bool?
    /// The page's `##` headings in order; on the project's list the first is its inbox.
    public var sections: [String]?
    public var inbox: String? { isList == true ? sections?.first : nil }
    /// Where each of `files` is.
    public var filePaths: [String] {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(
            TaskLines.filesFolder)
        return (files ?? []).map { folder.appendingPathComponent($0).path }
    }
    /// What "done" means for the task this page grew from (its **Done when:** line, `TaskLines.goal`).
    public var goal: String?
    /// True for a group of tasks (`TaskGroup`): its lines are tasks of their own, closed by the person, and the page
    /// holds what they came from (a call's notes, its transcript).
    public var group: Bool?
    /// The files kept with the page (`TaskAttach`), in its folder's `files`, by name.
    public var files: [String]?
    /// The person's words on the page, without its tasks (`TaskLines.notes`): what the task or the group is about.
    public var notes: String?
    /// The chat that made the page (its artifact's session), as a group says who made it.
    public var chat: String?
    public init(
        path: String, slug: String, title: String, modified: Double? = nil, tasks: [TaskLine], isList: Bool? = nil,
        sections: [String]? = nil, goal: String? = nil, group: Bool? = nil, files: [String]? = nil,
        notes: String? = nil, chat: String? = nil
    ) {
        self.path = path
        self.slug = slug
        self.title = title
        self.modified = modified
        self.tasks = tasks
        self.isList = isList
        self.sections = sections
        self.goal = goal
        self.group = group
        self.files = files
        self.notes = notes
        self.chat = chat
    }
}

/// A watched project's task pages (`WatchTopic.tasks`), read again when its `.kelp/artifacts` changes: the project's
/// list first, then the other pages with tasks, the latest changed first. `error` says why they couldn't be read.
public struct TasksEvent: RPCEvent, Equatable {
    public static let name = "event.tasks"
    public var repo: String
    public var pages: [TaskPage]
    public var error: String?
    public init(repo: String, pages: [TaskPage], error: String? = nil) {
        self.repo = repo
        self.pages = pages
        self.error = error
    }
}

/// The task pages of the project `repoId` names, or of the project that holds `cwd`, as `TasksEvent` sends them.
public struct TaskList: RPCMethod {
    public static let name = "task.list"
    public typealias Result = [TaskPage]
    public var repoId: String?, cwd: String?
    public init(repoId: String? = nil, cwd: String? = nil) {
        self.repoId = repoId
        self.cwd = cwd
    }
}

/// What the project's list is called when a first task makes it: its title and its first heading (the inbox), in
/// the words of the one who writes (the window's language; English from the CLI).
public struct TaskListNames: Codable, Equatable, Sendable {
    public var title: String, inbox: String
    public init(title: String, inbox: String) {
        self.title = title
        self.inbox = inbox
    }
    public static let english = TaskListNames(title: "Tasks", inbox: "Inbox")
}

/// Adds a task line. It goes on the page `path` names, or on the project's list (made with `names` if there is none
/// yet), as the last line under the heading `under`, or under the first heading. The project is `repoId`, or the one
/// that holds `cwd`. A line from an agent's program is `proposed`, whatever the call says, and an agent may propose at
/// most `TaskAdd.proposalsPerTurn` lines a turn. `chat` links a chat started for the task; `issue` is the issue it came
/// from (a line with that issue already gets the chat instead of a second line). Returns the page and the line written.
public struct TaskAdd: RPCMethod {
    public static let name = "task.add"
    public static let proposalsPerTurn = 3
    public struct Result: Codable, Equatable, Sendable {
        public var path: String, task: TaskLine
        public init(path: String, task: TaskLine) {
            self.path = path
            self.task = task
        }
    }
    public var repoId: String?, cwd: String?, path: String?, under: String?
    public var text: String
    public var issue: String?, chat: String?
    public var names: TaskListNames?
    public init(
        repoId: String? = nil, cwd: String? = nil, path: String? = nil, under: String? = nil, text: String,
        issue: String? = nil, chat: String? = nil, names: TaskListNames? = nil
    ) {
        self.repoId = repoId
        self.cwd = cwd
        self.path = path
        self.under = under
        self.text = text
        self.issue = issue
        self.chat = chat
        self.names = names
    }
}

/// Changes the task `task` names on the page `path`: its `state`, taking an agent's proposal (`accept`), adding a
/// `chat` started for it, or removing the line (`remove`; refused while chats are linked; the steps and notes under it
/// stay on the page, moved out to its place). Only the person closes or
/// cancels a task line: an agent's program may tick the steps under one (an indented line), and cancel what it
/// proposed.
/// `grow` makes the line a page of its own (the person's alone): a page titled with the line's words, a **Done when:**
/// line in `goalLabel`'s words, a heading named `grow` for its plan (none when it's empty), and the line becomes a link
/// to it.
/// `move` takes the line, with its id and chats and the steps and notes under it, to the page of that file (the same
/// one too), as the last line under the heading `under` (its first heading when nil); the person's alone. A page with
/// no heading gets one named `names.inbox` (English when nil).
/// Returns the line as written, or nil once removed.
public struct TaskChange: RPCMethod {
    public static let name = "task.change"
    public typealias Result = TaskLine?
    public var path: String, task: TaskRef
    public var state: TaskState?, accept: Bool?, chat: String?, remove: Bool?, grow: String?, goalLabel: String?
    public var move: String?, under: String?
    public var names: TaskListNames?
    public init(
        path: String, task: TaskRef, state: TaskState? = nil, accept: Bool? = nil, chat: String? = nil,
        remove: Bool? = nil, grow: String? = nil, goalLabel: String? = nil, move: String? = nil, under: String? = nil,
        names: TaskListNames? = nil
    ) {
        self.path = path
        self.task = task
        self.state = state
        self.accept = accept
        self.chat = chat
        self.remove = remove
        self.grow = grow
        self.goalLabel = goalLabel
        self.move = move
        self.under = under
        self.names = names
    }
}

/// Makes a group of tasks: a page of its own titled `title`, with `notes` under the title (what the tasks came from: a
/// call's summary) and `lines` as tasks under the heading `heading`, and `files` copied into its folder (`TaskAttach`).
/// The project is `repoId`, or the one that holds `cwd`. An agent's group is a proposal the person takes line by line
/// or whole; it counts as one of the agent's `TaskAdd.proposalsPerTurn` and holds at most `TaskGroup.most` lines.
/// The person's group may have no lines yet, for tasks to move into. Returns the page as `task.list` reads it.
public struct TaskGroup: RPCMethod {
    public static let name = "task.group"
    public static let most = 20
    public typealias Result = TaskPage
    public var repoId: String?, cwd: String?
    public var title: String, lines: [String]
    public var notes: String?, files: [String]?
    public var heading: String?
    public init(
        repoId: String? = nil, cwd: String? = nil, title: String, lines: [String], notes: String? = nil,
        files: [String]? = nil, heading: String? = nil
    ) {
        self.repoId = repoId
        self.cwd = cwd
        self.title = title
        self.lines = lines
        self.notes = notes
        self.files = files
        self.heading = heading
    }
}

/// Copies `files` into the folder of a task's page, where the page lists them (`TaskPage.files`): of the page `path`
/// itself (a group, a page a task grew into), or, with `task`, of the page that task line grew into. A line with no
/// page grows one first, as `TaskChange.grow` does with `grow` and `goalLabel`; that is the person's alone. A name
/// taken already gets a number. An agent attaches only files inside the project it works in. Returns the copies.
public struct TaskAttach: RPCMethod {
    public static let name = "task.attach"
    public typealias Result = [String]
    public var path: String, task: TaskRef?
    public var files: [String]
    public var grow: String?, goalLabel: String?
    public init(path: String, task: TaskRef? = nil, files: [String], grow: String? = nil, goalLabel: String? = nil) {
        self.path = path
        self.task = task
        self.files = files
        self.grow = grow
        self.goalLabel = goalLabel
    }
}
