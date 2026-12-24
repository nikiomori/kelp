import AppKit
import Core
import DesignKit
import KelpKit

/// A task's or a group's page in a tab of its own ("task:"), as ⤢ opens it from beside the table: the same page
/// (`TaskPeek`), following the projects' tasks while it shows.
@MainActor
final class TaskPageTab: PeekTab {
    /// The address names the task by its id once its line has one.
    var uri: String { peek.target.map(Self.uri) ?? given }
    private let given: String
    let view: NSView
    let peek: TaskPeek

    init(uri: String, app: AppModel) {
        given = uri
        let model = TasksModel(app: app)
        peek = TaskPeek(model: model, expands: false)
        view = peek
        peek.target = Self.target(uri)
        peek.onOpen = { app.workbench.open(Self.uri($0)) }
        model.start()
    }

    var title: String {
        switch peek.target {
        case .task(let id): TaskPeek.row(peek.model, id)?.task.title ?? TasksTab.title
        case .group(let path): TaskPeek.group(peek.model, path)?.page.title ?? TasksTab.title
        case nil: TasksTab.title
        }
    }
    var icon: NSImage? {
        if case .group = peek.target { return .symbol("folder") }
        return .symbol("checklist")
    }
    func focus() { view.window?.makeFirstResponder(peek) }
    func close() async -> Bool {
        guard await closeWords() else { return false }
        peek.model.stop()
        return true
    }

    /// The tab's address for what `target` shows.
    static func uri(_ target: TaskPeek.Target) -> String {
        let (kind, value) =
            switch target {
            case .task(let id): ("task", id)
            case .group(let path): ("group", path)
            }
        return "task:\(kind):" + (value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value)
    }
    /// What the address `uri` shows; nil when it names nothing.
    static func target(_ uri: String) -> TaskPeek.Target? {
        let parts = uri.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] == "task", let value = parts[2].removingPercentEncoding else { return nil }
        switch parts[1] {
        case "task": return .task(value)
        case "group": return .group(value)
        default: return nil
        }
    }
}

/// A tab with a task's page in it, whose words save themselves a moment after the last key. ⌘S saves them at once, and
/// quitting before they're in their file asks, as for any file.
@MainActor
protocol PeekTab: SavableTab {
    var peek: TaskPeek { get }
}

extension PeekTab {
    var isEdited: Bool { peek.words.field?.isEdited ?? false }
    var reopenURI: String? { uri }
    @discardableResult func save() async -> Bool { await peek.words.field?.save() ?? true }
    func discard() { peek.words.field?.discard() }
    func closeWords() async -> Bool { await peek.words.field?.close() ?? true }
}
