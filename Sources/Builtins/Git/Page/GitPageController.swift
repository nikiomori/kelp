import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// The Git page of one project: its bar (the branch, what is to pull and push, when it was fetched), its places down
/// the left, and the place chosen. History shows every branch or the one checked out, the search, the commits and the
/// one chosen; Branches is `BranchesPlace`.
@MainActor
final class GitPageController: NSViewController, NSSearchFieldDelegate {
    /// How many commits are read at first, and how many more at the list's end.
    nonisolated static let batch = 300

    /// What the history was asked for. An answer to an older question is dropped.
    struct Asked: Equatable {
        var limit = GitPageController.batch, head = false, find = ""
    }

    let app: AppModel, project: String
    let table = KeyTable()
    lazy var details = CommitDetailPane(app: app)
    private let empty = EmptyStateView(), loading = LoadingView(rows: true)
    private lazy var scope = CapsuleSegments(
        labels: [String(localized: "All branches"), "HEAD"], name: String(localized: "History"), target: self,
        action: #selector(scopeChosen))
    let search = NSSearchField.filter(placeholder: String(localized: "Message, author, hash"))
    let bar = Bar.content([])
    let split = NSSplitView()
    private(set) var place = GitPlace.history
    private(set) lazy var places = GitPlaceList(
        chosen: { [weak self] in self?.place ?? .history }, choose: { [weak self] in self?.go($0) })
    private(set) lazy var branches = BranchesPlace(app: app, folder: { [weak self] in self?.folder })
    /// Where the chosen place puts its filters and its content.
    private let placeBars = NSView(), placeContent = NSView()
    private var historyBars = NSView()

    private(set) var commits: [GraphCommit] = []
    private(set) var asked = Asked()
    var more = false
    private var info: BranchInfo?, fetched: Double?
    private var reading: Task<Void, Never>?
    private let typed = Debounce()
    private var divided = false
    private let watch: Watched
    /// The lanes the rows draw, as many as the widest commit read has and the table has room for (`fitLanes`). None
    /// in what a search found, where no line runs from row to row.
    var lanes = 0, widest = 0

    /// The project's own folder, where its git is read.
    var folder: String? { app.gitFolder(project: project)?.id }
    var projectName: String? { app.projectName(project) }

    init(app: AppModel, project: String) {
        self.app = app
        self.project = project
        watch = Watched(.git, in: app)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        setUpTable()
        search.delegate = self
        search.widthAnchor.constraint(equalToConstant: Metrics.searchField).isActive = true
        scope.selectedSegment = 0
        historyBars = Bar.content([scope], [search])
        let list = NSView()
        let scroll = table.enclosingScrollView ?? NSScrollView()
        list.pin(scroll)
        empty.place(in: list)
        loading.place(in: list)
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(list)
        split.addArrangedSubview(details.view)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)   // a taller page gives the room to the history
        details.actions = { [weak self] in self?.actions }
        details.project = project
        view = sourceLayout(
            bar: bar, sources: places.table.plainList("place"), bars: placeBars, content: placeContent)
        places.show(branches: nil)
        show(place: .history)
    }

    /// Shows `next`. Branches are read each time they are shown, and not before.
    func go(_ next: GitPlace) {
        guard next != place else { return }
        place = next
        show(place: next)
        places.show(branches: info?.local.count)   // chosen elsewhere (a test, a command): its row follows
        if next == .branches { branches.read() }
        view.window?.makeFirstResponder(next == .history ? table : branches.table)
    }
    private func show(place: GitPlace) {
        for holder in [placeBars, placeContent] { holder.subviews.forEach { $0.removeFromSuperview() } }
        placeBars.pin(place == .history ? historyBars : branches.bars)
        placeContent.pin(place == .history ? split : branches.content)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        loading.show(String(localized: "Reading the history…"))
        track(owner: self) { [weak self] in
            self?.folder
        } changed: { [weak self] in
            self?.watch.key = $0
        }
        track(owner: self) { [weak self] in
            self?.folder.flatMap { self?.app.latest(GitEvent.self, $0) }
        } changed: { [weak self] in
            self?.show($0)
        }
        // A fetch moves other branches' commits too, which the folder's own status doesn't say.
        track(owner: self) { [weak self] in
            Values(self?.running, self.map { BackgroundFetch.of($0.app).fetches })
        } changed: { [weak self] _ in
            guard let self else { return }
            showBar()
            if running == nil, info != nil { read() }
        }
    }
    /// The pull, push or fetch running on the project's branch, whoever started it.
    private var running: SyncState.Running? { folder.flatMap { GitSync.state(app).running[$0] } }

    /// Shown again, the page reads again: an agent may have committed on a branch that isn't checked out here.
    override func viewWillAppear() {
        super.viewWillAppear()
        if info != nil { read() }
        if place == .branches { branches.read() }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        fitLanes()
        placeDivider()
        if place == .branches { branches.placeDivider() }
    }

    /// The history takes two thirds at first. Placed once, with both parts on screen: a split takes no place for its
    /// divider while one of them is hidden.
    private func placeDivider() {
        guard !divided, !commits.isEmpty, split.bounds.height > 100 else { return }
        divided = true
        split.layoutSubtreeIfNeeded()
        split.setPosition(split.bounds.height * 0.66, ofDividerAt: 0)
    }

    func focus() { view.window?.makeFirstResponder(place == .history ? table : branches.table) }

    // MARK: Reading

    /// What the daemon says of the folder. The history is read again when a branch, HEAD or a remote moved.
    private func show(_ event: GitEvent?) {
        guard let event else { return }
        if let error = event.error { return showError(error) }
        guard let branches = event.branches else {
            if event.repos != nil { showError(String(localized: "This folder holds several repositories.")) }
            return
        }
        let stale = info != branches
        info = branches
        scope.setLabel(branches.current ?? "HEAD", forSegment: 1)
        places.show(branches: branches.local.count)
        showBar()
        if stale || commits.isEmpty { read() }
        if stale, place == .branches { self.branches.read() }
    }

    /// Reads the history as it is asked for now. The rows on show stay until the answer comes.
    func read() {
        guard let folder else { return }
        reading?.cancel()
        let asked = asked
        reading = Task { [weak self, app] in
            let method = GitGraph(
                id: folder, limit: asked.limit, whole: true, head: asked.head ? true : nil,
                find: asked.find.isEmpty ? nil : asked.find)
            let answer = await app.tryCall(method)
            guard !Task.isCancelled, let self, asked == self.asked else { return }
            if let graph = answer.value { show(graph) } else if let error = answer.error { showError(error) }
            fetched = await app.quiet(GitUnsynced(id: folder, limit: 1))?.fetched
            showBar()
        }
    }

    /// The commits read. The chosen one stays chosen, else the one checked out is, or the newest.
    func show(_ graph: GitGraph.Result) {
        let chosen = selected?.hash, first = commits.isEmpty && asked.find.isEmpty
        commits = graph.commits
        more = graph.more
        widest = asked.find.isEmpty ? commits.map(\.lanesDrawn).max() ?? 0 : 0
        loading.show(nil)
        fitLanes()
        table.reloadData()
        let head = commits.firstIndex(where: isHead)
        let row = commits.firstIndex { $0.hash == chosen } ?? (asked.find.isEmpty ? head : nil) ?? 0
        if commits.isEmpty {
            table.deselectAll(nil)
        } else {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
        details.show(selected, in: folder)
        split.arrangedSubviews.last?.isHidden = commits.isEmpty
        placeDivider()
        if first, row < commits.count { table.scrollRowToVisible(row) }   // the page opens at where you are
        if !commits.isEmpty {
            empty.show(nil)
        } else if asked.find.isEmpty {
            empty.show(
                String(localized: "No Commits Yet"), symbol: GitPageTab.symbol,
                text: String(localized: "The first commit shows here."))
        } else {
            empty.show(String(localized: "No Matches for “\(asked.find)”"), symbol: "magnifyingglass")
        }
    }

    private func showError(_ error: String) {
        loading.show(nil)
        guard commits.isEmpty else { return Banner.show(error, style: .error) }
        // Before the first commit there is no history to read, which git calls an error.
        if let info, info.head == nil { return show(GitGraph.Result(commits: [], more: false)) }
        split.arrangedSubviews.last?.isHidden = true
        empty.showError(
            String(localized: "Couldn’t Read the History"), text: error,
            buttons: [ClosureButton(title: String(localized: "Try Again")) { [weak self] in self?.read() }])
    }

    func readMore() {
        guard more else { return }
        more = false   // asked for once, until the answer says whether there is more again
        asked.limit += Self.batch
        read()
    }

    // MARK: What is asked for

    @objc private func scopeChosen() { ask { $0.head = scope.selectedSegment == 1 } }

    func controlTextDidChange(_ notification: Notification) {
        typed.after(Motion.appear) { [weak self] in self?.searchNow() }   // a word is looked for, not each letter
    }
    func searchNow() { ask { $0.find = search.stringValue.trimmingCharacters(in: .whitespaces) } }

    private func ask(_ change: (inout Asked) -> Void) {
        var next = Asked(head: asked.head, find: asked.find)
        change(&next)
        guard (next.head, next.find) != (asked.head, asked.find) else { return }
        asked = next
        table.scrollRowToVisible(0)
        read()
    }

    // MARK: The bar

    /// The bar's words and buttons. They are made again only when what they say changed.
    private func showBar() {
        let state = GitPageBar(
            name: projectName ?? "", branch: info?.current ?? info?.head ?? "", ahead: info?.ahead ?? 0,
            behind: info?.behind ?? 0, fetched: fetched.map { SyncPopover.fetched(Date(timeIntervalSince1970: $0)) },
            running: running?.title, publishes: info?.upstream == nil)
        guard state != shownBar else { return }
        shownBar = state
        bar.set(state.facts(), state.buttons { [weak self] in self?.sync($0) })
    }
    private(set) var shownBar: GitPageBar?

    private func sync(_ op: GitRemoteOp.Step) {
        guard let folder else { return }
        Task {
            if op == .push {
                _ = await GitSync.push(app, folder)
            } else if let error = await GitSync.run(app, folder, [op]),
                !GitSync.offerConflicts(app, error, [op], folder)
            {
                Banner.show(error, style: .error)
            }
        }
    }

    // MARK: The chosen commit

    var selected: GraphCommit? { commits.indices.contains(table.selectedRow) ? commits[table.selectedRow] : nil }

    /// What can be done to a commit, the panel's own menu. Git says by itself when an action moved something.
    var actions: CommitActions? {
        guard let folder else { return nil }
        return CommitActions(app: app, worktreeId: folder, info: info, commits: commits) { [app] method in
            Task {
                await app.call(method)
                app.watchAgain(.git, folder)
            }
        }
    }
    var remotes: Set<String> { Set(info?.remote ?? []) }
    func isHead(_ commit: GraphCommit) -> Bool { info?.head.map { !$0.isEmpty && commit.hash.hasPrefix($0) } ?? false }
}

/// What the page's bar says: the project, its branch, what there is to move and when the remote was last asked.
struct GitPageBar: Equatable {
    var name: String, branch: String, ahead: Int, behind: Int
    var fetched: String?, running: String?
    /// The branch is on no remote yet, so a push is worth offering with nothing counted.
    var publishes: Bool

    /// "4 commits to pull", "2 commits to push", or both; nil when there is nothing to move.
    var standing: String? {
        let words = [
            behind > 0 ? String(localized: "\(behind) commits to pull") : nil,
            ahead > 0 ? String(localized: "\(ahead) commits to push") : nil
        ]
        .compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }
    /// The button to press now: what is to pull comes first.
    var primary: GitRemoteOp.Step? { behind > 0 ? .pull : ahead > 0 ? .push : nil }

    @MainActor func facts() -> [NSView] {
        let title = NSTextField.label(name, font: .ui(TextSize.body, weight: .semibold), color: .labelColor)
        let glyph = NSImageView(image: .symbol(GitPageTab.symbol))
        glyph.symbolConfiguration = .chrome(Metrics.iconSmall)
        glyph.contentTintColor = .secondaryLabelColor
        let place = NSStackView(views: [glyph, Self.fact(branch)])
        place.spacing = Metrics.gapTight
        return [title, place] + [running ?? standing, running == nil ? fetched : nil].compactMap { $0.map(Self.fact) }
    }

    @MainActor func buttons(_ press: @escaping @MainActor (GitRemoteOp.Step) -> Void) -> [NSButton] {
        func button(_ title: String, _ op: GitRemoteOp.Step, on: Bool) -> NSButton {
            let button: NSButton =
                primary == op && running == nil
                ? NSButton.primary(ClosureButton(title: title) { press(op) }) : TextButton(title) { press(op) }
            button.isEnabled = on && running == nil
            return button
        }
        return [
            button(String(localized: "Fetch"), .fetch, on: true),
            button(Self.counted(String(localized: "Pull"), behind), .pull, on: behind > 0),
            button(Self.counted(String(localized: "Push"), ahead), .push, on: ahead > 0 || publishes)
        ]
    }

    private static func counted(_ word: String, _ count: Int) -> String { count > 0 ? "\(word) \(count)" : word }
    @MainActor private static func fact(_ words: String) -> NSTextField {
        let label = NSTextField.label(words, font: .uiDigits(TextSize.caption), color: .secondaryLabelColor)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        return label
    }
}
