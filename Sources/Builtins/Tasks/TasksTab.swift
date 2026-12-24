import AppKit
import Core
import DesignKit
import KelpKit

/// The "tasks:" tab (Window › Tasks): every project's tasks in one place, laid out as Artifacts Overview is — its bar,
/// the column of lists on the left, the rows on the right. The lines themselves live on the projects' pages; the tab
/// only gathers them.
@MainActor
final class TasksTab: PeekTab {
    static let uri = "tasks:"
    static var title: String { String(localized: "Tasks") }

    let uri: String
    let view: NSView
    private let controller: TasksController
    var title: String { Self.title }
    var icon: NSImage? { .symbol("checklist") }

    init(uri: String, app: AppModel) {
        self.uri = uri
        controller = TasksController(model: TasksModel(app: app))
        view = controller.view
    }
    var peek: TaskPeek { controller.peek }
    func focus() { controller.focus() }
    func close() async -> Bool { await closeWords() }
    var canGroup: Bool { controller.list.selected.count > 1 }
    func group() { controller.groupChosen() }
}

/// Lays the tab out (its bar, the lists, the rows) and follows the model.
@MainActor
final class TasksController: NSViewController {
    let model: TasksModel
    let sources: TaskSourceList
    let list: TaskTable
    let board: TaskBoard
    /// The page of the chosen task or group, beside the table (`TaskPeek`); hidden until a click.
    let peek: TaskPeek
    /// The page's width beside the table: none while it's closed, three fifths of the room while it shows.
    private var pageWidth: NSLayoutConstraint?, pageShare: NSLayoutConstraint?
    private lazy var views = CapsuleSegments(
        labels: [String(localized: "Table"), String(localized: "Board")], name: String(localized: "View"), target: self,
        action: #selector(viewChosen))
    private let facts = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    private let search = NSSearchField.filter(placeholder: String(localized: "Search"))
    private lazy var failureBar = FailureBar { [weak self] in self?.readAgain() }
    private lazy var proposals = TaskProposalBar(model: model)
    let empty = EmptyStateView()
    /// The wait: the list's rows to come, or a spinner over the board, which has no rows.
    private let loading = LoadingView(rows: true, rowHeight: Metrics.rowTwoLine), boardLoading = LoadingView()
    private var shown = false
    lazy var quickLook = QuickLookList { [weak self] in
        self?.list.chosen.map { URL(fileURLWithPath: $0.pageFile) }
    }

    init(model: TasksModel) {
        self.model = model
        sources = TaskSourceList(model: model)
        list = TaskTable(model: model)
        board = TaskBoard(model: model)
        peek = TaskPeek(model: model, expands: true)
        super.init(nibName: nil, bundle: nil)
        list.table.onSpace = { [weak self] in self?.togglePreview() }
        list.onOpen = { [weak self] in self?.showPage($0) }
        list.onChoose = { [weak self] row in
            guard let self, !peek.isHidden, let row else { return }
            peek.target = .task(row.id)
        }
        peek.onOpen = { [weak self] in self?.showPage($0) }
        peek.words.onBack = { [weak self] in self?.open(true) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        facts.lineBreakMode = .byTruncatingTail
        facts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        search.target = self
        search.action = #selector(searched)
        search.widthAnchor.constraint(equalToConstant: Metrics.searchField).isActive = true
        let write = TextButton(String(localized: "New Task…")) { [weak self] in
            guard let self else { return }
            model.app.part { QuickEntry(app: model.app) }.show(repo: model.currentProject)
        }
        write.toolTip = String(localized: "Write a task down (⌃⌥⌘T from anywhere)")
        views.controlSize = .small
        let bar = Bar.content([facts], [write, search, views])

        let content = NSView()
        content.pin(list.scroll)
        content.pin(board.scroll)
        empty.place(in: content)
        loading.place(in: content)
        boardLoading.place(in: content)
        // The bars over the rows are as tall as what they say, and take no room while hidden.
        let bars = DesignKit.bars(failureBar, proposals)
        // With both bars hidden it takes no height, so the rows start at the top.
        bars.setHuggingPriority(.required, for: .vertical)
        // The page comes in beside the rows, as Notion's side peek does, a line between them.
        let area = NSView(), rule = NSBox()
        rule.boxType = .separator
        for part in [content, rule, peek] {
            part.translatesAutoresizingMaskIntoConstraints = false
            area.addSubview(part)
        }
        let closed = peek.widthAnchor.constraint(equalToConstant: 0)
        pageWidth = closed
        pageShare = peek.widthAnchor.constraint(equalTo: area.widthAnchor, multiplier: 3 / 5)
        NSLayoutConstraint.activate([
            closed,
            content.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            content.topAnchor.constraint(equalTo: area.topAnchor),
            content.bottomAnchor.constraint(equalTo: area.bottomAnchor),
            rule.leadingAnchor.constraint(equalTo: content.trailingAnchor),
            rule.widthAnchor.constraint(equalToConstant: Metrics.hairline),
            rule.topAnchor.constraint(equalTo: area.topAnchor),
            rule.bottomAnchor.constraint(equalTo: area.bottomAnchor),
            peek.leadingAnchor.constraint(equalTo: rule.trailingAnchor),
            peek.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            peek.topAnchor.constraint(equalTo: area.topAnchor),
            peek.bottomAnchor.constraint(equalTo: area.bottomAnchor)
        ])
        peek.isHidden = true
        rule.isHidden = true
        self.rule = rule
        view = sourceLayout(bar: bar, sources: sources.table.plainList("s"), bars: bars, content: area)
    }

    /// Shows `target`'s page beside the table, which narrows to the names. The page takes three fifths of the room.
    func showPage(_ target: TaskPeek.Target) {
        guard !asBoard else {
            if case .task(let id) = target, let row = model.rows.first(where: { $0.id == id }) {
                TaskActions.open(model.app, row)
            }
            return
        }
        peek.target = target
        guard peek.isHidden else { return }
        open(true)
    }
    /// Esc: the page beside the table goes, and the table shows its columns again.
    func closePage() {
        guard !peek.isHidden else { return }
        peek.target = nil
        open(false)
        view.window?.makeFirstResponder(list.table)
    }
    override func cancelOperation(_ sender: Any?) { closePage() }
    private var rule: NSView?
    private func open(_ on: Bool) {
        peek.isHidden = !on
        rule?.isHidden = !on
        list.namesOnly = on
        pageWidth?.isActive = !on
        pageShare?.isActive = on
    }

    /// ⌘V in the table: the files or the picture on the pasteboard are kept with the page beside it, or the chosen
    /// task.
    @objc func paste(_ sender: Any?) {
        guard let target = peek.target ?? list.chosen.map({ .task($0.id) }), TaskPeek.paste(model, target) else {
            return NSSound.beep()
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The lines, the chats' states (a mark turns), the list chosen and the words searched.
        // The list kept in the window's state, once it is read.
        track(owner: self) { [model] in
            model.app.uiState[TasksModel.sourceKey]?.string
        } changed: { [model] in
            model.restore($0)
        }
        track(owner: self) { [model] in
            Values(model.rows, model.source, model.find, model.failures, model.waiting, model.board, model.folded)
        } changed: { [weak self] _ in
            self?.reload()
        }
    }
    override func viewDidAppear() {
        super.viewDidAppear()
        shown = true
        model.start()
        reload()   // what was put up before the lines were asked for said nothing yet
        if model.waiting, model.rows.isEmpty {
            (asBoard ? boardLoading : loading).wait(String(localized: "Reading the tasks…"))
        }
    }
    override func viewDidDisappear() {
        super.viewDidDisappear()
        shown = false
        model.stop()
    }

    func focus() { view.window?.makeFirstResponder(list.table) }

    /// ⌥⌘G: the chosen lines become a group, named by the person.
    func groupChosen() { TaskActions.group(model.app, list.selected) }

    private func reload() {
        let rows = model.rows
        let open = rows.count { $0.task.state == .open && $0.task.depth == 0 }
        let groups = Set(rows.filter { $0.page.group == true }.map(\.page.path)).count
        let counts = [String(localized: "\(open) open"), groups == 0 ? nil : String(localized: "\(groups) groups")]
        facts.stringValue = open == 0 ? "" : counts.compactMap { $0 }.joined(separator: " · ")
        sources.show(rows)
        let sections = TaskViews.sections(
            rows, model.source, find: model.find, projectName: model.projectName,
            day: { DaySections.title($0, now: Date()) })
        // Until the tab shows, the lines aren't asked for: no list says it's empty yet.
        let waiting = (model.waiting || !shown) && rows.isEmpty
        views.selectedSegment = model.board ? 1 : 0
        views.setEnabled(model.source != .journal, forSegment: 1)
        list.scroll.isHidden = asBoard
        if asBoard { closePage() }
        board.scroll.isHidden = !asBoard || waiting   // its empty columns would say there are no tasks
        let columns =
            asBoard
            ? TaskViews.board(rows, model.source, find: model.find, projectName: model.projectName, inPR: model.inPR)
            : []
        if asBoard { board.show(columns) } else { list.show(sections) }
        failureBar.show(model.failures.isEmpty ? nil : model.failures.joined(separator: "; "))
        proposals.show(rows)
        if !waiting {
            for view in [loading, boardLoading] {
                Task {
                    await view.settled()
                    view.show(nil)
                }
            }
        }
        // A board keeps its empty columns, unless a search found nothing.
        let found = !searching || columns.contains { !$0.rows.isEmpty }
        let none = (asBoard ? rows.isEmpty || !found : sections.isEmpty) && !waiting
        let record = NSButton(title: String(localized: "New Task…"), target: self, action: #selector(newTask))
        empty.show(
            none ? emptyTitle(rows) : nil, symbol: "checklist", text: none ? emptyText(rows) : nil,
            buttons: rows.isEmpty || model.source == .inbox ? [record] : [])
    }

    /// The logbook is a list of days: it has no board.
    private var asBoard: Bool { model.board && model.source != .journal }
    private var searching: Bool { !model.find.trimmingCharacters(in: .whitespaces).isEmpty }

    private func emptyTitle(_ rows: [TaskRow]) -> String {
        if rows.isEmpty { return String(localized: "No Tasks Yet") }
        if searching { return String(localized: "No Tasks Found") }
        return switch model.source {
        case .inbox: String(localized: "The Inbox Is Empty")
        case .now: String(localized: "No Agent Works on a Task")
        case .waiting: String(localized: "Nothing Waits for You")
        case .journal: String(localized: "The Logbook Is Empty")
        case .tag: String(localized: "No Tasks with This Tag")
        case .all, .project: String(localized: "No Open Tasks")
        }
    }
    private func emptyText(_ rows: [TaskRow]) -> String? {
        if rows.isEmpty { return String(localized: "Write the first one down: ⌃⌥⌘T from anywhere.") }
        return switch model.source {
        case .inbox: String(localized: "What you write down with ⌃⌥⌘T lands here, until you move it onto a page.")
        case .now: String(localized: "Hand a task to an agent with ▶: it shows here while the agent works.")
        case .waiting: String(localized: "Agents’ questions, work to review and their proposals show here.")
        case .journal: String(localized: "Tasks you close or cancel stay here.")
        default: nil
        }
    }

    @objc private func viewChosen() { model.board = views.selectedSegment == 1 }
    @objc private func newTask() { model.app.part { QuickEntry(app: model.app) }.show(repo: model.currentProject) }
    @objc private func searched() { model.find = search.stringValue }
    private func readAgain() { for id in model.watching { model.app.watchAgain(.tasks, id) } }
}
