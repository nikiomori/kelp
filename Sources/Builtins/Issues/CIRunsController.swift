import AppKit
import Core
import DesignKit
import KelpKit

/// CI of the branch on screen: runs → jobs → steps, and under them what broke in the picked job (`CIJobPane`; the
/// latest failure opens by itself). Run Workflow… starts workflows that are started by hand. It uses GitHub Actions
/// (gh) or GitLab (glab); without them, it shows a button that installs and signs in. The globe opens the project's
/// pages on its site.
@MainActor
final class CIRunsController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    private static let runsShortest: CGFloat = 200   // the least the runs' list shrinks to
    private static let logShortest: CGFloat = 120   // and the log under it
    let app: AppModel
    init(app: AppModel) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    final class Item: NSObject {
        enum Kind { case run(CIRuns.Run), job(CIRuns.Job, run: Int), step(CIRuns.Step), fold(CIRuns.StepRow, job: Int) }
        let kind: Kind
        var children: [Item]?
        init(_ kind: Kind) { self.kind = kind }
        var id: Int? {
            switch kind {
            case .run(let run): run.id
            case .job(let job, _): job.id
            case .step, .fold: nil
            }
        }
        /// What stays open across a refresh, because a refresh makes every item anew.
        var key: String? {
            switch kind {
            case .run(let run): "run \(run.id)"
            case .job(let job, _): "job \(job.id)"
            case .fold(let fold, let job): "fold \(job) \(fold.steps.first?.name ?? "")"
            case .step: nil
            }
        }
    }
    let outline = ListOutlineView()
    private let branch = BranchChip()   // in the same place as Source Control's, so switching panels doesn't move it
    private let empty = EmptyStateView()
    /// Shown until the first answer for the workspace comes (gh can take seconds), so the panel isn't blank meanwhile.
    private let loading = LoadingView(rows: true)
    private lazy var checkAgain: NSButton = {   // as large as the setup button beside it
        let button = ClosureButton(title: String(localized: "Try Again")) { [weak self] in self?.reload() }
        button.bezelStyle = .push
        return button
    }()
    private let setupButton = NSButton()
    private var setup: Forge.Setup?
    private let webButton = IconButton(nil, tip: "", target: nil, action: nil)
    private var moreButton: NSButton?
    var pages: GitWebPages.Pages?
    lazy var jobPane: CIJobPane = {
        let pane = CIJobPane(app: app)
        pane.onChange = { [weak self] in self?.reload() }
        pane.runOf = { [weak self] id in self?.run(id) }
        return pane
    }()
    /// The log's half of the split, shown once a job is picked. When empty, it took most of the height and left the
    /// runs a strip.
    private var logPane: (view: NSView, room: NSLayoutConstraint, split: NSSplitView)?
    let workflowsButton = IconButton(nil, tip: "", target: nil, action: nil)
    var runs: [Item] = []
    /// The folder `runs` were read for: another folder's runs don't stay under this one's error.
    private var runsFor: String?
    private(set) lazy var failureBar = FailureBar { [weak self] in self?.reload() }
    var workflows: [CIRuns.Workflow] = []
    var worktree: String?
    var branchName = ""
    private var autoOpened = Set<Int>()
    /// The list being shown, while its open runs are read again.
    private var applying: Task<Void, Never>?
    let clock = CIClock()
    private let history = CIHistoryStrip()

    override func loadView() {
        let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) { [weak self] in
            self?.showMore()
        }
        workflowsButton.isHidden = true
        for (button, symbol, tip) in [
            (workflowsButton, "play.fill", String(localized: "Run Workflow…")),
            (webButton, "arrow.up.forward.square", String(localized: "Open in Browser"))
        ] {
            button.image = .symbol(symbol, tip)
            button.toolTip = tip
            button.setAccessibilityLabel(tip)
            button.target = self
        }
        moreButton = more
        workflowsButton.action = #selector(runWorkflow)
        webButton.action = #selector(showPages)
        webButton.isHidden = true
        history.onPick = { [weak self] in self?.reveal($0) }
        let header = Bar.panel([branch], [workflowsButton, webButton, more])

        let scroll = outline.plainList("ci")
        outline.indentationPerLevel = 12
        outline.rowSizeStyle = .custom
        outline.dataSource = self
        outline.delegate = self
        outline.menu = NSMenu()
        outline.menu?.delegate = self
        outline.target = self
        outline.action = #selector(rowClicked)
        setupButton.bezelStyle = .push
        setupButton.target = self
        setupButton.action = #selector(runSetup)
        if #available(macOS 26, *) {
            setupButton.tintProminence = .primary
        } else {
            setupButton.bezelColor = .controlAccentColor
        }

        let bottom = jobPane.view

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(scroll)
        split.addArrangedSubview(bottom)
        split.setHoldingPriority(.init(260), forSubviewAt: 0)   // the runs keep their room, and the log takes the rest
        let top = failureBar.under(header)
        let stack = stacked(top, history, split)
        empty.place(in: stack, under: top)
        loading.place(in: stack, under: top)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.runsShortest).isActive = true
        bottom.isHidden = true
        logPane = (bottom, bottom.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.logShortest), split)
        view = stack
        track(owner: self) { [app] in
            app.workbench.workspaceId
        } changed: { [weak self, app] in
            self?.worktree = $0
            self?.failureBar.show(nil)
            self?.branch.title = app.worktree($0)?.branch ?? ""   // set before the runs come, so the header names it
            self?.loadPages()
            if app.latest(CIEvent.self, app.gitKey($0)) == nil {
                self?.loading.show(String(localized: "Reading the runs…"))
            }
        }
        track(owner: self) { [weak self, app] in
            app.latest(CIEvent.self, app.gitKey(self?.worktree))
        } changed: { [weak self] in
            self?.apply($0)
        }
    }

    /// Reads the pages from origin, not from gh, so they're there even when gh or glab isn't set up.
    private func loadPages() {
        guard let worktreeId = worktree else { return }
        pages = nil
        webButton.isHidden = true
        Task {
            // Only a decoration: without the pages there's no globe.
            let found = await app.quiet(GitWebPages(worktreeId: worktreeId)) ?? nil
            guard worktreeId == worktree else { return }
            pages = found
            webButton.isHidden = found == nil
        }
    }

    @objc private func showPages() {
        guard let pages else { return }
        Forge.menu(pages).popUp(positioning: nil, at: NSPoint(x: 0, y: webButton.bounds.height + 4), in: webButton)
    }

    private func showMore() {
        guard let button = moreButton else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Refresh"), action: #selector(refreshPressed), keyEquivalent: "")
            .target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func refreshPressed() { reload() }

    @objc private func runSetup() { if let setup { Forge.run(setup, in: app) } }

    /// When shown, the log takes about half the height and the runs keep the rest; when hidden, the runs have it all.
    private func showLogPane(_ on: Bool) {
        guard let pane = logPane, pane.view.isHidden == on else { return }
        if view.window != nil { pane.split.crossfade(Motion.base) }   // half the panel changes hands, so not at once
        pane.view.isHidden = !on
        pane.room.isActive = on
        if on { pane.split.setPosition(pane.split.bounds.height * 0.45, ofDividerAt: 0) }
    }

    // MARK: loading

    // The runs of the workspace on screen are watched all the time (`FailedRuns`, the icon's dot), so not again here.
    override func viewDidAppear() {
        super.viewDidAppear()
        clock.start()
    }
    override func viewDidDisappear() {
        super.viewDidDisappear()
        clock.stop()
    }

    /// Refresh, and what runs after starting runs: the daemon reads them now, and keeps looking for a while.
    func reload() { if let worktree { app.watchAgain(.ci, app.gitKey(worktree)) } }

    private func apply(_ event: CIEvent?) {
        guard let event, event.worktree == app.gitKey(worktree) else { return }
        loading.show(nil)
        // A newer list replaces the rows that the last list's jobs were being opened in, so that task stops at its
        // next step.
        applying?.cancel()
        applying = Task {
            if let error = event.error {
                // This folder's runs, read before, stay under a line that says why they couldn't be read again.
                if !runs.isEmpty, runsFor == event.worktree, Forge.passing(error) { return failureBar.show(error) }
                failureBar.show(nil)
                branch.title = app.worktree(worktree)?.branch ?? ""   // still names whose runs these would be
                workflowsButton.isHidden = true
                show(note: error, failed: true)
                return
            }
            failureBar.show(nil)
            runsFor = event.worktree
            branchName = event.result?.branch ?? ""
            branch.title = branchName
            // What was open stays open across a refresh, and its jobs are read again.
            let open = Set(
                runs.flatMap { [$0] + openBelow($0) }.filter { outline.isItemExpanded($0) }.compactMap(\.key))
            let selected = (outline.item(atRow: outline.selectedRow) as? Item)?.id
            let was = Dictionary(runs.compactMap { run in run.key.map { ($0, run) } }) { first, _ in first }
            // Where the rows stand, before the new list: a run or two that came or went then moves the others, not
            // jumps them.
            let places = outline.rowPlaces(rowKey)
            runs = (event.result?.runs ?? []).map { run in
                let item = Item(.run(run))
                // An open run keeps its rows until they're read again, because when shut and opened a moment later the
                // list jumped.
                if let key = item.key, open.contains(key) { item.children = was[key]?.children }
                return item
            }
            workflows = event.result?.workflows ?? []
            workflowsButton.isHidden = workflows.isEmpty
            show(
                note: runs.isEmpty ? String(localized: "No CI Runs Yet") : nil,
                detail: String(localized: "No runs on \(branchName) yet."))
            clock.clear()
            history.show(CIRuns.history(allRuns))
            let reopen = { [self] (run: Item) in
                outline.expandItem(run)
                for item in openBelow(run) where open.contains(item.key ?? "") { outline.expandItem(item) }
                if let job = run.children?.first(where: { $0.id == selected }),
                    case let row = outline.row(forItem: job), row >= 0
                {
                    outline.selectRowIndexes([row], byExtendingSelection: false)
                }
            }
            let now = Set(runs.compactMap(\.key))
            outline.reloadSettling(
                from: places, came: now.subtracting(was.keys), gone: Set(was.keys).subtracting(now), rowKey
            ) {
                outline.reloadData()
                for run in runs where open.contains(run.key ?? "") && run.children != nil { reopen(run) }
            }
            for run in runs where open.contains(run.key ?? "") {
                // A run that was over when its jobs were last read has nothing new to say.
                if run.children != nil, case .run(let before)? = was[run.key ?? ""]?.kind, before.finished { continue }
                let read = await readJobs(run)
                guard !Task.isCancelled else { return }
                if read { reopen(run) }
            }
            guard !Task.isCancelled else { return }
            // When a workflow's latest run failed (what Source Control's CI line shows), the run opens at its first
            // failed job, with the job's log. It does so once, so closing it sticks.
            let failing = Set(CIRuns.latest(allRuns).filter(\.failed).map(\.id))
            if let item = runs.first(where: { failing.contains($0.id ?? -1) }), let id = item.id,
                autoOpened.insert(id).inserted
            {
                await expand(item, openFailed: true)
            }
        }
    }

    /// A row's name across a refresh, which makes every item anew. A step is named by its place under its job.
    private func rowKey(_ row: Int) -> String? {
        guard let item = outline.item(atRow: row) as? Item else { return nil }
        if let key = item.key { return key }
        guard let parent = outline.parent(forItem: item) as? Item, let above = parent.key else { return nil }
        return "\(above) step \(outline.childIndex(forItem: item))"
    }

    /// Shows in the list the run of a mark in the strip.
    private func reveal(_ run: CIRuns.Run) {
        guard let item = runs.first(where: { $0.id == run.id }) else { return }
        let row = outline.row(forItem: item)
        guard row >= 0 else { return }
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
    }

    /// A run's jobs and the folds of their steps, top down, in the order they have to be opened.
    private func openBelow(_ run: Item) -> [Item] { (run.children ?? []).flatMap { [$0] + ($0.children ?? []) } }

    /// With `failed`, `text` is the error and says what fixes it (`showForge`); else `detail` is the line under it.
    private func show(note text: String?, detail: String? = nil, failed: Bool = false) {
        if failed, let text {
            setup = empty.showForge(
                text, failed: String(localized: "Couldn’t Read the Runs"),
                noRemote: (
                    String(localized: "CI runs show here once this project has a remote on GitHub."),
                    "git remote add origin <url>", nil
                ), setupButton: setupButton, checkAgain: checkAgain)
        } else {
            setup = nil
            empty.show(text, symbol: "checkmark.seal", text: detail)
        }
        // The runs and the log hide together, because the log's divider alone under the header drew a second line
        // there.
        outline.enclosingScrollView?.superview?.isHidden = text != nil
        if text != nil {
            showLogPane(false)
            jobPane.clear()
        }
    }

    /// Reads a run's jobs (again) into its rows. Returns false when they couldn't be read, or a newer list came
    /// meanwhile.
    private func readJobs(_ item: Item) async -> Bool {
        guard case .run(let run) = item.kind, let worktree else { return false }
        // On failure the banner says why, and the jobs are asked for again next time.
        guard let jobs = await app.call(CIJobs(worktreeId: worktree, run: run.id)) else { return false }
        guard runs.contains(where: { $0 === item }) else { return false }   // these rows are gone now
        item.children = jobs.map { job in
            let jobItem = Item(.job(job, run: run.id))
            jobItem.children = CIRuns.rows(job.steps).map { row in
                if case .one(let step) = row { return Item(.step(step)) }
                let fold = Item(.fold(row, job: job.id))
                fold.children = row.steps.map { Item(.step($0)) }
                return fold
            }
            return jobItem
        }
        outline.reloadItem(item, reloadChildren: true)
        return true
    }

    func expand(_ item: Item, openFailed: Bool) async {
        guard case .run = item.kind else { return }
        if item.children == nil, await !readJobs(item) { return }
        outline.expandItem(item)
        if openFailed,
            let failed = item.children?.first(where: {
                if case .job(let job, _) = $0.kind { job.failed } else { false }
            })
        {
            outline.expandItem(failed)
            let row = outline.row(forItem: failed)
            if row >= 0 { outline.selectRowIndexes([row], byExtendingSelection: false) }
        }
    }

    func showLog(_ job: CIRuns.Job, run: Int) {
        guard let worktree else { return }
        showLogPane(true)
        jobPane.show(job, run: run, in: worktree)
    }

}
