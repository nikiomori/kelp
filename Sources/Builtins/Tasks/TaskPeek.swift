import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// A task's or a group's page, as Notion's side peek shows it beside the table, or in a tab of its own
/// (`TaskPageTab`): a bar with where the task is, ⤢ (open it in a tab, beside the table only) and ⋯, over the page
/// itself (`TaskPageView`). Files dropped on it or pasted with ⌘V are kept with the task.
@MainActor
final class TaskPeek: NSView {
    /// What the page shows: a task (by its row's id) or a group (by its page's file).
    enum Target: Hashable {
        case task(String)
        case group(String)
    }

    let model: TasksModel
    /// What's shown, and its words.
    let words: TaskWords
    var target: Target? {
        get { words.target }
        set { words.show(newValue) }
    }
    /// What the page's own links open (a task's group, a group's task): beside the table, its next page.
    var onOpen: (Target) -> Void = { _ in }
    private let place = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    private let host = NSHostingView(rootView: AnyView(EmptyView()))

    init(model: TasksModel, expands: Bool) {
        self.model = model
        words = TaskWords(model: model)
        super.init(frame: .zero)
        place.lineBreakMode = .byTruncatingMiddle
        place.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let tip = String(localized: "Open in a Tab")
        let expand = IconButton(.symbol("arrow.up.left.and.arrow.down.right"), tip: tip) { [weak self] in
            guard let self, let target else { return }
            model.app.workbench.open(TaskPageTab.uri(target))
        }
        let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) {}
        more.onClick = { [weak self, weak more] in
            guard let self, let more else { return }
            let menu = NSMenu()
            switch target {
            case .task(let id): Self.row(model, id).map { TaskActions.fill(menu, model.app, $0) }
            case .group(let path):
                menu.add(String(localized: "Show in Markdown")) {
                    self.model.app.workbench.open(TabURI.file(path))
                }
            case nil: break
            }
            more.popUpMenuBelow(menu)
        }
        // The page scrolls inside the room it's given: its height is the pane's, never its words' (it would shrink the
        // window to them).
        host.sizingOptions = []
        let bar = Bar.content([place], (expands ? [expand] : []) + [more])
        let stack = NSStackView(views: [bar, host])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.setHuggingPriority(.defaultLow, for: .vertical)
        pin(stack)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        host.rootView = AnyView(
            TaskPageView(model: model, words: words, place: { [weak self] in self?.place.stringValue = $0 }) {
                [weak self] in self?.onOpen($0)
            })
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The task's row, or the group's page and its rows, as the model has them now. A line with no id goes by its
    /// number (`TaskRow.id`), and is found by it once more when it has got one.
    static func row(_ model: TasksModel, _ id: String) -> TaskRow? {
        let rows = model.rows
        return rows.first { $0.id == id } ?? rows.first { "\($0.page.path)#\($0.task.line)" == id }
    }
    static func group(_ model: TasksModel, _ path: String) -> (page: TaskPage, rows: [TaskRow])? {
        guard let repo = repo(model, holding: path),
            let page = model.app.latest(TasksEvent.self, repo)?.pages.first(where: { $0.path == path })
        else { return nil }
        return (page, model.rows.filter { $0.page.path == path })
    }
    /// The project that has the page `path`.
    static func repo(_ model: TasksModel, holding path: String) -> String? {
        model.watching.first { model.app.latest(TasksEvent.self, $0)?.pages.contains { $0.path == path } == true }
    }

    /// Keeps the files `paths` with what `target` shows.
    static func attach(_ model: TasksModel, _ target: Target, _ paths: [String]) {
        if !paths.isEmpty { keeper(model, target)?(paths) }
    }
    /// What keeps files with what `target` shows now, for files that are ready only later: by then the task's row may
    /// go by another id.
    private static func keeper(_ model: TasksModel, _ target: Target) -> (@MainActor ([String]) -> Void)? {
        let app = model.app
        switch target {
        case .task(let id):
            guard let row = row(model, id) else { return nil }
            return { TaskActions.attach(app, to: row, $0) }
        case .group(let path): return { TaskActions.attach(app, toPage: path, $0) }
        }
    }

    /// ⌘V: the files on the pasteboard, or a picture (a screenshot) saved as a PNG first, kept with `target`.
    /// The pasteboard is read at once, since it may change; the picture is saved off the main thread. Returns false
    /// when the pasteboard holds neither.
    @discardableResult
    static func paste(_ model: TasksModel, _ target: Target, from board: NSPasteboard = .general) -> Bool {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let urls, !urls.isEmpty {
            attach(model, target, urls.map(\.path))
            return true
        }
        guard let image = NSImage(pasteboard: board), image.isValid else { return false }
        let keep = keeper(model, target)
        Task {
            do {
                let file = try await Task.detached(priority: .userInitiated) { try save(image) }.value
                keep?([file.path])
            } catch {
                Banner.show(
                    String(localized: "Couldn’t keep the picture: \(error.localizedDescription)"), style: .error)
            }
        }
        return true
    }
    /// Saves a pasted picture as a PNG in a temporary folder of its own.
    nonisolated private static func save(_ image: NSImage) throws -> URL {
        guard let tiff = image.tiffRepresentation,
            let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent(String(localized: "Pasted Image") + ".png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: file)
        return file
    }

    override var acceptsFirstResponder: Bool { true }
    @objc func paste(_ sender: Any?) {
        guard let target, Self.paste(model, target) else { return NSSound.beep() }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { target == nil ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        guard let target, !urls.isEmpty else { return false }
        Self.attach(model, target, urls.map(\.path))
        return true
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
}
