import Agents
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// The empty workspace, in one column on one left edge. It shows where the workspace is, a field for the default
/// agent's first task with Make at its foot, and then what can be opened here, one click each, in the "+" menu's order
/// (`NewTabChoices`): the agents beside a terminal and what extensions open, then what to run. At its foot is what went
/// on in the project (`Contributions.statistics`). Nothing is in a box: names are grey, and the agent Return starts is
/// in full ink.
@MainActor
final class StartView: NSView {
    var onAgent: ((String) -> Void)?
    /// Starts the default agent with what was typed (the workspace takes its name from the text), and says what of it
    /// was pasted.
    var onPrompt: ((_ agent: String, _ text: String, _ pasted: [String]?) -> Void)?
    var onOpen: ((String) -> Void)?
    /// When no agent is on this Mac, installs one of the suggested agents in a terminal tab here.
    var onInstall: ((AgentManifest) -> Void)?
    private lazy var prompt: StartPrompt = {
        let name = app.catalog.name(def)
        return StartPrompt(
            placeholder: String(localized: "What should \(name) do? ↩ starts it"),
            accessibilityLabel: String(localized: "First task for \(name)"))
    }()
    private let def: String
    /// The remote project's host, whose agents the page offers; nil on this Mac.
    private let host: String?
    /// What's typed, kept by the editor area, because this view is made again whenever the workspace's agents change.
    var draft: String {
        get { prompt.value }
        set { prompt.value = newValue }
    }
    var onDraft: ((String) -> Void)? {
        get { prompt.onChange }
        set { prompt.onChange = newValue }
    }
    /// The rows of the agents on show, by agent id. Their plan limits follow the daemon without making the view again,
    /// so what's typed stays.
    private var rowsById: [String: StartRow] = [:]
    private let planLine = NSTextField(wrappingLabelWithString: "")
    private let planSwitch = TextButton("")
    private lazy var planBar = NSStackView(views: [planLine, planSwitch])

    private let app: AppModel
    init(app: AppModel, worktree w: Worktree) {
        self.app = app
        def = app.catalog.defaultAgent(in: w)
        let remote = RemoteHost.of(w.path)
        host = remote?.host
        lists = StartColumns(agentGroup, openGroup, stacked: Self.apart)
        run = RunGroup(app: app, workspace: w.id)
        super.init(frame: .zero)
        let repo = app.repo(w.repoId)
        let icon = NSImageView(image: .symbol("folder"))
        if let repo { ProjectIcon.show(repo.path, in: icon, app: app) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.symbolConfiguration = .chrome(Metrics.iconEmpty)
        icon.contentTintColor = .tertiaryLabelColor
        let title = NSTextField(labelWithString: "")
        track(owner: title) {   // a group whose only chat moves out loses its name while this page is up
            let group = app.worktree(w.id) ?? w
            return app.groupName(group) ?? app.projectName(group.repoId) ?? group.displayName
        } changed: { [weak title] in
            title?.stringValue = $0
        }
        title.font = .ui(TextSize.title, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // The window bar shows the folder. For a remote project the bar has the local stand-in, so the host and path
        // are given here. A group on a branch says so, because its code isn't the project's.
        let onBranch =
            repo.map { $0.path != w.path } == true
            ? String(
                localized: "On its own branch \(w.branch), from \(w.base.isEmpty ? repo?.baseBranch ?? "" : w.base)")
            : ""
        // A host and path is a name, cut in its middle; the branch's sentence goes on to a second line instead.
        let place = remote.map { "\($0.host):\($0.path)" }
        let folder = place.map(NSTextField.init(labelWithString:)) ?? NSTextField(wrappingLabelWithString: onBranch)
        folder.font = .ui(TextSize.body)
        folder.textColor = .secondaryLabelColor
        folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folder.maximumNumberOfLines = 2
        folder.cell?.truncatesLastVisibleLine = true
        if place != nil { folder.lineBreakMode = .byTruncatingMiddle }
        folder.isHidden = folder.stringValue.isEmpty

        let agents = NewTabChoices.agents(app, in: w)

        let names = NSStackView(views: [title, folder])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = Metrics.lineGap
        let hero = NSStackView(views: [icon, names])
        hero.spacing = Metrics.inset

        let code = codeChoice(w, repo)
        let field = agents.contains { $0.id == def } ? promptField() : nil
        agentGroup.show(agents.isEmpty ? installRows() : agentRows(agents))
        // The rows are made again when what they offer changes (Database, once the workspace's databases are read).
        let choices = { [weak self] in NewTabChoices.open(app, w) { self?.onOpen?(TabURI.terminal()) } }
        track(owner: openGroup) {
            choices().map(\.title)
        } changed: { [weak openGroup] _ in
            openGroup?.settleInPage { openGroup?.show(choices().map(StartRow.init)) }
        }
        let parts = [hero, code, field, field == nil ? nil : planBar, TemplateGroup(app: app, workspace: w), lists, run]
        for part in parts.compactMap({ $0 }) { stack.addArrangedSubview(part) }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Self.apart
        stack.detachesHiddenViews = true
        if code != nil { stack.setCustomSpacing(Self.codeGap, after: hero) }
        // The page sits in a scroll view, so a low window scrolls the list rather than growing to hold it.
        let page = FlippedView()
        page.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.documentView = page
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        pin(scroll)
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        let width = stack.widthAnchor.constraint(equalToConstant: Metrics.pageColumn)
        // Narrower in a narrow editor area, under the window's own size: at 750, the inspector opened beside an empty
        // workspace widened the window by its column.
        width.priority = .windowSizeStayPut - 10
        top = stack.topAnchor.constraint(equalTo: page.topAnchor, constant: Self.apart)   // placed in `layout`
        NSLayoutConstraint.activate([
            page.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            page.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            page.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor).withPriority(
                NSLayoutConstraint.Priority.defaultLow.rawValue),
            stack.centerXAnchor.constraint(equalTo: page.centerXAnchor), top,
            page.bottomAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor, constant: Self.apart),
            width, stack.leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor, constant: Self.apart),
            icon.widthAnchor.constraint(equalToConstant: Metrics.tilePage),
            icon.heightAnchor.constraint(equalToConstant: Metrics.tilePage)
        ])
        for part in stack.arrangedSubviews where part !== code {
            part.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        if let field { followPlans(under: field) }
        // A remote project's agents keep their logs on the host, and chats with no project are no project's.
        if remote == nil, !NoProject.holds(repo) { showStatistics(of: w) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private let stack = NSStackView()
    let agentGroup = StartGroup(String(localized: "Agents"))
    private let openGroup = StartGroup(String(localized: "Open"))
    private let lists: StartColumns, run: RunGroup
    // The page's own measures, where no token is the one it has: its blocks stand 24 apart (and in from the page's
    // edges), the choice of where the code lives 14 under the name it is about, the plan's warning 10 under the field,
    // and the page sits 30 over the middle.
    private static let apart: CGFloat = 24, codeGap: CGFloat = 14, warningGap: CGFloat = 10, lift: CGFloat = 30
    /// The side of an agent's logo, in the field and on its row.
    static var logo: CGFloat { TextSize.of(Metrics.appIcon) }
    private var top = NSLayoutConstraint(), placedFor: CGFloat = 0
    /// The stack sits a little above the middle for the page's height (at the top in a low window), and stays there as
    /// parts come in late under the field (Templates, Run, the plans): only a new height places it again.
    override func layout() {
        super.layout()
        guard bounds.height != placedFor else { return }
        subviews.forEach { $0.layoutSubtreeIfNeeded() }   // the stack's height, which its place depends on
        guard stack.frame.height > 0 else { return }
        placedFor = bounds.height
        top.constant = max(Self.apart, ((bounds.height - stack.frame.height) / 2 - Self.lift).rounded())
    }

    /// In a narrow pane the two columns become one.
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        let narrow = size.width - 2 * Self.apart < Metrics.pageNarrow
        lists.narrow = narrow
        run.narrow = narrow
    }

    /// Reads what went on in the project and fades it in at the page's foot, where nothing stands after it to move.
    private func showStatistics(of workspace: Worktree) {
        guard let read = app.extensions.all.statistics else { return }
        Task { [weak self] in
            guard let statistics = await read(workspace), let self else { return }
            statistics.isHidden = true
            stack.addArrangedSubview(statistics)
            statistics.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            stack.settle { statistics.isHidden = false }
        }
    }

    /// For a group in the project's folder with nothing on it yet, the choice of where its code lives. It can share the
    /// project's folder (a group splits the screen), or get a branch of its own in its own folder (a branch splits the
    /// code). The branch is made when picked, and this empty group goes as the screen moves to the branch's group.
    /// Beside the choice is a branch that's already there, or a pull request. Returns nil for the project's own screen,
    /// a group already on a branch, and a project on a host.
    private func codeChoice(_ worktree: Worktree, _ repo: Repo?) -> NSView? {
        guard let repo, app.groupName(worktree) != nil, worktree.path == repo.path, RemoteHost.of(repo.path) == nil
        else {
            return nil
        }
        let app = self.app
        let label = NSTextField(labelWithString: String(localized: "Code"))
        label.font = .ui(TextSize.row)
        label.textColor = .secondaryLabelColor
        let place = CapsuleSegments(
            labels: [String(localized: "Project Folder"), String(localized: "Own Branch")],
            name: String(localized: "Where It Works"))
        place.controlSize = .small
        place.selectedSegment = 0
        place.setToolTip(String(localized: "Shares the project’s files with its other chats"), forSegment: 0)
        place.setToolTip(
            String(localized: "A new branch from \(repo.baseBranch) in a folder of its own"), forSegment: 1)
        // Once Own Branch is picked, the screen moves to the branch's group.
        let pick = ClosureTarget { [weak place] in
            guard place?.selectedSegment == 1 else { return }
            place?.isEnabled = false
            app.workbench.newBranch(repo: repo.id)
        }
        place.target = pick
        place.action = #selector(ClosureTarget.fire)
        codePick = pick
        let other = TextButton(String(localized: "Choose Branch…")) {
            app.workbench.newBranchAsking(repo: repo.id)
        }
        other.toolTip = String(localized: "A branch with a name, one that’s there, or a pull request")
        let row = NSStackView(views: [label, place, other])
        row.spacing = Metrics.gapWide
        // A folder of repositories (`RepoKey`) gets the branch in each of them, which the choice says under it.
        guard let repos = app.latest(GitEvent.self, app.gitKey(worktree.id))?.repos else { return row }
        let list = repos.joined(separator: ", ")
        place.setToolTip(
            String(localized: "A new branch in each repository, side by side in a folder of its own: \(list)"),
            forSegment: 1)
        let note = NSTextField(labelWithString: String(localized: "Own Branch makes it in each repository: \(list)"))
        note.font = .ui(TextSize.caption)
        note.textColor = .secondaryLabelColor
        let both = NSStackView(views: [row, note])
        both.orientation = .vertical
        both.alignment = .leading
        both.spacing = Metrics.lineGap
        return both
    }
    private var codePick: ClosureTarget?   // kept here because a control doesn't retain its target

    /// The first six agents, then one row for the rest (a menu with the catalog at its foot), or the catalog when there
    /// are no others.
    private func agentRows(_ agents: [AgentManifest]) -> [NSView] {
        let app = self.app
        var rows = agents.prefix(NewTabChoices.shown).map { agent in
            let isDefault = agent.id == def
            let row = StartRow(
                image: app.catalog.icon(agent.id, size: Self.logo), title: agent.name,
                shortcut: isDefault ? NewTabChoices.defaultKey(app).map(KeyBindings.display) : nil,
                isDefault: isDefault
            ) { [weak self] in self?.start(agent.id) }
            row.offerNewGroup()
            rowsById[agent.id] = row
            return row
        }
        let rest = Array(agents.dropFirst(NewTabChoices.shown))
        let catalog: @MainActor () -> Void = { SettingsWindow.show(app, section: "catalog") }
        guard !rest.isEmpty else {
            let title = String(localized: "Agent Catalog…")
            return rows + [StartRow(image: .symbol("square.grid.2x2"), title: title, action: catalog)]
        }
        weak var shown: StartRow?
        let more = StartRow(image: .symbol("ellipsis"), title: String(localized: "\(rest.count) More")) {
            [weak self] in
            let menu = NSMenu.moreAgents(
                rest, icon: { app.catalog.icon($0) }, start: { self?.start($0) }, catalog: catalog)
            shown?.popUpMenuBelow(menu)
        }
        more.setAccessibilityLabel(String(localized: "More Agents…"))
        shown = more
        rows.append(more)
        return rows
    }

    private func installRows() -> [NSView] {
        Self.installRows(app, host: host) { [weak self] in self?.onInstall?($0) }
    }

    /// Sets up the plan warning under the `field` and keeps the plans current as the limits change.
    private func followPlans(under field: NSView) {
        planBar.spacing = Metrics.gapWide
        planLine.font = .ui(TextSize.row)
        planLine.textColor = .secondaryLabelColor
        planSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        track(owner: self) { [app] in
            app.latest(LimitsEvent.self)?.usage
        } changed: { [weak self] _ in
            self?.showPlans(under: field)
        }
    }

    /// Shows each agent's plan on its row, and under the field what to know when the default agent is nearly out.
    private func showPlans(under field: NSView) {
        let plans = app.extensions.all.plans
        let notes = plans?.notes() ?? [:]
        for (id, row) in rowsById { row.show(notes[id]) }
        let name = app.catalog.name(def)
        let warning = plans?.warning(def, name, rowsById.keys.filter { $0 != def })
        let other = warning?.instead
        stack.settle {   // what's under the warning slides as it comes and goes
            planBar.hideInPage(warning == nil)   // first, so a warning that goes leaves its picture
            planLine.stringValue = warning?.text ?? ""
            planSwitch.isHidden = other == nil
            stack.setCustomSpacing(planBar.isHidden ? Self.apart : Self.warningGap, after: field)
        }
        if let other, let otherName = app.catalog.all.first(where: { $0.id == other })?.name {
            planSwitch.title = String(localized: "Start in \(otherName)")
            planSwitch.onClick = { [weak self] in self?.start(other) }
        }
    }

    /// Starts the agent with what was typed, if anything.
    private func start(_ agent: String) {
        let text = prompt.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { onAgent?(agent) } else { onPrompt?(agent, text, prompt.pasted) }
    }

    /// Builds the field: the default agent's icon and the text, where Return starts the agent with the text. Make sits
    /// in the field's foot, and each word fills the field.
    private func promptField() -> NSView {
        prompt.onReturn = { [weak self] typed in
            let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            if let self, !text.isEmpty { onPrompt?(def, text, prompt.pasted) }
        }
        let icon = NSImageView(image: app.catalog.icon(def, size: Self.logo) ?? NSImage())
        let row = NSStackView(views: [icon, prompt])
        row.spacing = Metrics.gapWide
        row.alignment = .top
        icon.widthAnchor.constraint(equalToConstant: Self.logo).isActive = true
        icon.heightAnchor.constraint(equalTo: icon.widthAnchor).isActive = true
        let box = Self.field(row, MakeWords { [weak self] k in self?.draftMake(k) })
        prompt.onFocus = { [weak box] in box?.focused = $0 }
        return box
    }

    /// The field's box: `top` and Make's words at its foot, in from its edges as far as the text.
    static func field(_ top: NSView, _ make: MakeWords) -> FieldBox {
        let column = NSStackView(views: [top, make])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = MakeWords.apart
        column.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: warningGap, right: Metrics.inset)
        let box = FieldBox()
        box.pin(column)
        for part in [top, make] {
            part.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -2 * Metrics.inset).isActive = true
        }
        return box
    }

    func focus() { if prompt.superview != nil { prompt.focus() } }

    /// Puts the Make line in the field with the caret after it, because what to make is the user's to say.
    private func draftMake(_ kind: Make.Kind) {
        prompt.value = Make.line(kind)
        prompt.focus()
    }
}
