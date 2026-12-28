import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit

/// What a page shows (`TaskPeek`) and its words, written on in place (`PageField`): a task's notes and steps, a group's
/// notes. A task that's only a line gets a page with the first of them.
@MainActor @Observable
final class TaskWords {
    @ObservationIgnored let model: TasksModel
    private(set) var target: TaskPeek.Target?
    /// Nil until the task is found.
    private(set) var field: PageField?
    /// Called when the page left is shown again: its words couldn't be saved, and the person stays to see to it.
    @ObservationIgnored var onBack: () -> Void = {}

    init(model: TasksModel) {
        self.model = model
        track(owner: self) { [weak self] in
            self?.found
        } changed: { [weak self] in
            self?.follow($0)
        }
    }

    /// Shows `target`; the words of the page it leaves are saved.
    func show(_ target: TaskPeek.Target?) {
        guard target != self.target else { return }
        let left = (self.target, field)
        (self.target, field) = (target, nil)
        follow(found)
        guard let words = left.1 else { return }
        Task {
            guard await !words.close() else { return }
            (self.target, field) = left
            onBack()
        }
    }

    // MARK: The field

    /// Where the target's words are, as the project's pages say now.
    private struct Found: Equatable {
        /// The target by the id its task has now: a line gets one with its first change.
        let target: TaskPeek.Target
        let repo: String
        /// The page the words are on, and the page of the task's line.
        let path: String?, line: String
    }
    private var found: Found? {
        switch target {
        case .task(let id):
            return TaskPeek.row(model, id).map {
                Found(target: .task($0.id), repo: $0.repo, path: $0.grownPage, line: $0.page.path)
            }
        case .group(let path):
            return TaskPeek.repo(model, holding: path).map {
                Found(target: .group(path), repo: $0, path: path, line: path)
            }
        case nil: return nil
        }
    }

    private func follow(_ found: Found?) {
        guard let found else { return }   // gone from its page, or not read yet
        if target != found.target { target = found.target }
        if let field {
            if field.path == nil, let path = found.path { field.made(path) }   // files dropped on the page made it
        } else {
            field = make(found)
        }
    }

    private func make(_ found: Found) -> PageField? {
        let app = model.app
        // A page made later is beside the line's, so the links of both lead to the same places.
        let place = PageFieldPlace(
            path: found.path, folder: (found.line as NSString).deletingLastPathComponent,
            make: { [weak self] in await self?.grow(found.target) },
            keep: { picture, page in
                let kept = await app.call(TaskAttach(path: page, files: [picture]))?.first
                return kept.map { TaskLines.filesFolder + "/" + ($0 as NSString).lastPathComponent }
            })
        guard let field = app.extensions.all.pageField?(place) else { return nil }   // Files' own, which is always on
        let editor = field.editor
        if case .group = found.target {
            editor.placeholder = String(localized: "Write notes")
        } else {
            editor.placeholder = String(localized: "Write notes, or “[] ” for a step")
        }
        editor.takeFiles = { [weak self] files in
            guard let self, let target else { return }
            TaskPeek.attach(model, target, files.map(\.path))
        }
        editor.steps = PageSteps(
            state: { line in
                guard let step = TaskLines.line(line) else { return .plain }
                if step.proposed == true { return .proposed }
                let isFree = TaskWork.of((step.chats ?? []).compactMap(app.session)) == .none
                return step.state == .open && isFree ? .open : .plain
            },
            tip: { String(localized: "Do with \(app.catalog.name(TaskActions.lastAgent(app)))") },
            run: { [weak field] line in
                Task { if let row = await field?.row(line, found.repo, app) { TaskActions.run(app, row) } }
            },
            take: { [weak field] line in
                Task { if let row = await field?.row(line, found.repo, app) { TaskActions.take(app, row) } }
            })
        return field
    }

    /// Makes the task a page for its first words, and returns the page.
    private func grow(_ target: TaskPeek.Target) async -> String? {
        guard case .task(let id) = target, let row = TaskPeek.row(model, id) else {
            Banner.show(String(localized: "This task is no longer on its page."), style: .error)
            return nil
        }
        let change = TaskChange(
            path: row.page.path, task: TaskRef(row.task), grow: "", goalLabel: String(localized: "Done when"))
        let app = model.app
        guard let line = await app.call(change) ?? nil else { return nil }
        // The target gets its id with the list (`follow`): until then nothing goes by it.
        return TaskRow(task: line, page: row.page, repo: row.repo, work: row.work).grownPage
    }
}

extension PageField {
    /// The step on a line of the words as a task of its page's, once the file has it.
    fileprivate func row(_ line: Int, _ repo: String, _ app: AppModel) async -> TaskRow? {
        guard await save(), let path else { return nil }
        let lines = editor.text.components(separatedBy: "\n")
        guard lines.indices.contains(line - 1), var step = TaskLines.line(lines[line - 1]) else { return nil }
        step.line = fileLine(line)
        let pages = app.latest(TasksEvent.self, repo)?.pages ?? []
        var page =
            pages.first { $0.path == path }
            ?? TaskPage(path: path, slug: "", title: editor.url.lastPathComponent, tasks: [])
        page.tasks = [step]
        return TaskViews.rows([(repo, [page])], session: app.session).first
    }
}
