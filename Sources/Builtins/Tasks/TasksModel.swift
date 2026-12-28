import Core
import DesignKit
import Foundation
import KelpKit

/// What the Tasks tab shows: every project's task lines, from one watch per project (`WatchTopic.tasks`), with the
/// work of each line's chats from the sessions the app already has. The chosen list is the window's state (`UIState`),
/// so it is where it was the next time the tab opens.
@MainActor
@Observable
final class TasksModel {
    static let sourceKey = "tasks.source", boardKey = "tasks.board"

    @ObservationIgnored let app: AppModel
    var source: TaskSource {
        didSet {
            guard source != oldValue, !restoring else { return }
            chosen = true
            keepSource()
        }
    }
    /// True once the person picked a list here; until then the tab follows the one kept in the window's state, which
    /// may come after the tab (a tab restored at launch opens before the state is read).
    @ObservationIgnored private var chosen = false
    @ObservationIgnored private var restoring = false
    func restore(_ name: String?) {
        guard !chosen, let kept = Self.source(name), kept != source else { return }
        restoring = true
        source = kept
        restoring = false
    }
    var find = ""
    /// The headings of the table folded shut, by title: for as long as the tab is open.
    var folded: Set<String> = []
    /// True when the rows show as the board. Kept as the list is, in the window's state.
    var board: Bool {
        didSet {
            guard board != oldValue else { return }
            let app = self.app, board = self.board
            Task { _ = await app.uiState.save(Self.boardKey, .bool(board)) }
        }
    }
    /// The projects whose tasks are watched while the tab shows.
    private(set) var watching: [String] = []
    @ObservationIgnored private var watches: [Watched] = []

    init(app: AppModel) {
        self.app = app
        source = Self.source(app.uiState[Self.sourceKey]?.string) ?? .now
        board = app.uiState[Self.boardKey]?.bool ?? false
    }

    func start() {
        let ids = app.repos.map(\.id)
        guard ids != watching || watches.isEmpty else { return }
        watching = ids
        watches = ids.map { id in
            let watch = Watched(.tasks, in: app)
            watch.key = id
            return watch
        }
    }
    func stop() { watches = [] }

    /// Every task line of the watched projects, with its chats' work: the same rows until a line or the state of one of
    /// its chats changes. Any other chat's change, many a second, made and compared them all.
    var rows: [TaskRow] {
        let read = watching.map { (repo: $0, pages: app.latest(TasksEvent.self, $0)?.pages ?? []) }
        let chats = TaskViews.chats(of: read.flatMap(\.pages), among: app.sessions)
        return madeRows.value(from: Values(watching, read.map(\.pages), chats.map(\.id), chats.map(\.status))) {
            TaskViews.rows(read, session: app.session)
        }
    }
    private let madeRows = Kept<Values<[String], [[TaskPage]], [String], [AgentStatus]>, [TaskRow]>()

    /// Whether a project's lines haven't come yet.
    var waiting: Bool { watching.contains { app.latest(TasksEvent.self, $0) == nil } }

    /// Why a project's lines couldn't be read, by its name.
    var failures: [String] {
        watching.compactMap { id in app.latest(TasksEvent.self, id)?.error.map { "\(projectName(id)): \($0)" } }
    }

    func projectName(_ id: String) -> String { app.projectName(id) ?? id }

    /// Whether a chat of the task has its branch's pull request open, as the project's pull requests were last read.
    func inPR(_ row: TaskRow) -> Bool {
        let branches = (row.task.chats ?? []).compactMap { app.worktree(app.session($0)?.worktreeId)?.branch }
        guard !branches.isEmpty, let open = app.latest(PRsEvent.self, row.repo)?.prs else { return false }
        return open.contains { branches.contains($0.headRefName) }
    }

    /// The project new lines go to: the one on screen, or the first one.
    var currentProject: String? {
        if case .project(let id) = source { return id }
        return app.worktree(app.workbench.workspaceId)?.repoId ?? app.repos.first?.id
    }

    // A list that names a project or a tag isn't kept: it may be gone next time.
    private func keepSource() {
        guard let name = Self.kept.first(where: { $0.value == source })?.key else { return }
        let app = self.app
        Task { _ = await app.uiState.save(Self.sourceKey, .string(name)) }
    }
    private static let kept: [String: TaskSource] = [
        "inbox": .inbox, "now": .now, "waiting": .waiting, "all": .all, "journal": .journal
    ]
    static func source(_ name: String?) -> TaskSource? { kept[name ?? ""] }
}
