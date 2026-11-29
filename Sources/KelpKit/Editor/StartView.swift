import Agents
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// The empty workspace. It shows where the workspace is, a field for the default agent's first task with Make at its
/// foot, and then what can be opened here, one click each, in the "+" menu's order (`NewTabChoices`): the agents as
/// tiles with their plans, a terminal and what extensions open, and what to run.
@MainActor
final class StartView: NSView {
    var onAgent: ((String) -> Void)?
    /// Starts the default agent with what was typed (the workspace takes its name from the text).
    var onPrompt: ((String, String) -> Void)?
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
    /// The tiles of the agents on show, by agent id. Their plan limits follow the daemon without making the view again,
    /// so what's typed stays.
    private var tilesById: [String: AgentTile] = [:]
    /// All the tiles, including the one for the remaining agents. Either they all keep room for a plan, or none does.
    private var allTiles: [AgentTile] = []
    private let planLine = NSTextField(wrappingLabelWithString: "")
    private let planSwitch = TextButton("")
    private lazy var planBar = NSStackView(views: [planLine, planSwitch])

    private let app: AppModel
    init(app: AppModel, worktree w: Worktree) {
        self.app = app
        def = app.catalog.defaultAgent(in: w)
        let remote = RemoteHost.of(w.path)
        host = remote?.host
        super.init(frame: .zero)
        let repo = app.repo(w.repoId)
        let icon = NSImageView(image: .symbol("folder"))
        if let repo { ProjectIcon.show(repo.path, in: icon, app: app, initial: false) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.symbolConfiguration = .chrome(Metrics.iconHero)
        icon.contentTintColor = .tertiaryLabelColor
        let title = NSTextField(labelWithString: app.groupName(w) ?? app.projectName(w.repoId) ?? w.displayName)
        title.font = .ui(TextSize.title, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.alignment = .center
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
        folder.alignment = .center
        folder.maximumNumberOfLines = 2
        folder.cell?.truncatesLastVisibleLine = true
        if place != nil { folder.lineBreakMode = .byTruncatingMiddle }
        folder.isHidden = folder.stringValue.isEmpty

        let agents = NewTabChoices.agents(app, in: w)
        // The hint names Open Quickly's key as it stands, and is left out when the command has none.
        let quick = app.extensions.keyText("files.quickOpen")
        let hint = NSTextField(
            labelWithString: quick.map { String(localized: "A file, an agent or a command: \($0)") } ?? "")
        hint.isHidden = quick == nil
        hint.font = .ui(TextSize.row)
        hint.textColor = .secondaryLabelColor

        var views: [NSView] = [icon, title, folder]
        let code = codeChoice(w, repo)
        if let code { views.append(code) }
        let field = agents.contains { $0.id == def } ? promptField() : nil
        if let field { views += [field, planBar] }
        let templates = TemplateGroup(app: app, workspace: w)
        views.append(templates)
        let agentsHead = Self.heading(String(localized: "Agents")), openHead = Self.heading(String(localized: "Open"))
        let agentList = agents.isEmpty ? StartCard(rows: installRows()) : tiles(agents)
        // The card is made again when what it offers changes (Database, once the workspace's databases are read).
        let openCard = NSStackView()
        let choices = { [weak self] in NewTabChoices.open(app, w) { self?.onOpen?(TabURI.terminal()) } }
        track(owner: openCard) {
            choices().map(\.title)
        } changed: { [weak openCard] _ in
            guard let openCard else { return }
            openCard.settleInPage {
                let card = StartCard(rows: choices().map(StartRow.init), columns: 2)
                openCard.setViews([card], in: .top)
                card.widthAnchor.constraint(equalTo: openCard.widthAnchor).isActive = true
            }
        }
        let run = RunGroup(app: app, workspace: w.id)
        views += [agentsHead, agentList, openHead, openCard, run, hint]
        for view in views { stack.addArrangedSubview(view) }
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = Metrics.gapTight
        stack.detachesHiddenViews = true
        stack.setCustomSpacing(Self.near, after: icon)
        stack.setCustomSpacing(code == nil ? Self.apart : Metrics.inset, after: folder.isHidden ? title : folder)
        if let code { stack.setCustomSpacing(Self.apart, after: code) }
        if let field { stack.setCustomSpacing(Self.apart, after: field) }
        for head in [agentsHead, openHead] { stack.setCustomSpacing(Metrics.gap, after: head) }
        stack.setCustomSpacing(Metrics.blockGap, after: agentList)
        stack.setCustomSpacing(Metrics.blockGap, after: templates)
        stack.setCustomSpacing(Self.near, after: run)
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
        let width = stack.widthAnchor.constraint(equalToConstant: 460)
        width.priority = .defaultHigh
        top = stack.topAnchor.constraint(equalTo: page.topAnchor, constant: Self.apart)   // placed in `layout`
        NSLayoutConstraint.activate([
            page.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            page.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            page.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor).withPriority(
                NSLayoutConstraint.Priority.defaultLow.rawValue),
            stack.centerXAnchor.constraint(equalTo: page.centerXAnchor), top,
            page.bottomAnchor.constraint(greaterThanOrEqualTo: stack.bottomAnchor, constant: Self.apart),
            width, stack.leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor, constant: Self.apart),
            icon.widthAnchor.constraint(equalToConstant: Self.hero),
            icon.heightAnchor.constraint(equalToConstant: Self.hero),
            title.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            folder.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        // Each group's heading starts over its rows' icons, and the field, the tiles and the cards are as wide as the
        // page.
        for head in [agentsHead, openHead, run.head] {
            head.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: Self.headInset).isActive = true
        }
        for part in [field, templates, agentList, openCard, run].compactMap({ $0 }) {
            part.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        followPlans(in: stack, after: field)
    }
    required init?(coder: NSCoder) { fatalError() }

    private let stack = NSStackView()
    // The page's own measures, where no token is the one it has: its blocks stand 24 apart (and in from its edges),
    // a line under the hero or over the hint 16, the hero's frame is 56 (its `iconHero` symbol and a project's icon
    // drawn up to it), and it sits 30 over the middle.
    private static let apart: CGFloat = 24, near = Metrics.inset + Metrics.gapTight, hero: CGFloat = 56
    private static let lift: CGFloat = 30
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

    /// Where a group's heading starts: over the icons of its rows.
    static let headInset = StartCard.inset + StartRow.inset

    static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .ui(TextSize.caption, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    /// Lays out the first six agents as tiles, four to a row, then one tile for the rest (a menu with the catalog at
    /// its foot), or the catalog when there are no others.
    private func tiles(_ agents: [AgentManifest]) -> NSView {
        let app = self.app
        var all: [AgentTile] = agents.prefix(NewTabChoices.shown).map { agent in
            let key = agent.id == def ? NewTabChoices.defaultKey(app).map(KeyBindings.display) : nil
            let tile = AgentTile(
                image: app.catalog.icon(agent.id, size: Metrics.iconEmpty), title: agent.name, key: key,
                isDefault: agent.id == def
            ) { [weak self] in
                self?.start(agent.id)
            }
            tile.offerNewGroup()
            tilesById[agent.id] = tile
            return tile
        }
        let rest = Array(agents.dropFirst(NewTabChoices.shown))
        let catalog: @MainActor () -> Void = { SettingsWindow.show(app, section: "catalog") }
        if rest.isEmpty {
            all.append(
                AgentTile(
                    image: .symbol("square.grid.2x2"), title: String(localized: "Agent Catalog…"), key: nil,
                    isDefault: false, action: catalog))
        } else {
            weak var tile: AgentTile?
            let icons = rest.prefix(3).map { app.catalog.icon($0.id, size: Metrics.iconMenu) }
            let more = AgentTile(stack: icons, title: String(localized: "\(rest.count) More")) { [weak self] in
                guard let self, let tile else { return }
                let menu = NSMenu.moreAgents(
                    rest, icon: { app.catalog.icon($0) }, start: { [weak self] in self?.start($0) }, catalog: catalog)
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: tile)   // a tile isn't flipped: 4 pt below
            }
            more.setAccessibilityLabel(String(localized: "More Agents…"))
            tile = more
            all.append(more)
        }
        allTiles = all
        let rows = stride(from: 0, to: all.count, by: Self.perRow).map { first in
            let row = NSStackView(views: (first..<first + Self.perRow).map { $0 < all.count ? all[$0] : NSView() })   // a short last row keeps the width
            row.distribution = .fillEqually
            row.alignment = .top
            row.spacing = Metrics.gap
            return row as NSView
        }
        let grid = NSStackView(views: rows)
        grid.orientation = .vertical
        grid.spacing = Metrics.gap
        for row in rows { row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true }
        return grid
    }
    private static let perRow = 4

    private func installRows() -> [NSView] {
        Self.installRows(app, host: host) { [weak self] in self?.onInstall?($0) }
    }

    /// Sets up the plan warning and keeps the plans current as the limits change. `under` is the view the warning sits
    /// under (the field), or nil when the default agent isn't installed.
    private func followPlans(in stack: NSStackView, after under: NSView?) {
        if under != nil {
            planBar.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            stack.setCustomSpacing(Self.apart, after: planBar)
        }
        planBar.spacing = Metrics.gapWide
        planLine.font = .ui(TextSize.row)
        planLine.textColor = .secondaryLabelColor
        planSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        showPlans(in: stack, after: under)
        track(owner: self) { [app] in
            app.latest(LimitsEvent.self)?.usage
        } changed: { [weak self, weak stack] _ in
            if let stack { self?.showPlans(in: stack, after: under) }
        }
    }

    /// Shows each agent's plan on its tile, and under the field what to know when the default agent is nearly out.
    private func showPlans(in stack: NSStackView, after under: NSView?) {
        let plans = app.extensions.all.plans
        let notes = plans?.notes() ?? [:]
        for (id, tile) in tilesById { tile.show(notes[id]) }
        let anyPlan = tilesById.keys.contains { notes[$0] != nil }
        let name = app.catalog.name(def)
        let warning = plans?.warning(def, name, tilesById.keys.filter { $0 != def })
        let other = warning?.instead
        stack.settle {   // what's under the tiles and the warning slides as they grow
            for tile in allTiles { tile.roomForPlan = anyPlan }
            planBar.hideInPage(warning == nil)   // first, so a warning that goes leaves its picture
            planLine.stringValue = warning?.text ?? ""
            planSwitch.isHidden = other == nil
            if let under { stack.setCustomSpacing(planBar.isHidden ? Self.apart : Metrics.gapWide, after: under) }
        }
        if let other, let otherName = app.catalog.all.first(where: { $0.id == other })?.name {
            planSwitch.title = String(localized: "Start in \(otherName)")
            planSwitch.onClick = { [weak self] in self?.start(other) }
        }
    }

    /// Starts the agent with what was typed, if anything.
    private func start(_ agent: String) {
        let text = prompt.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { onAgent?(agent) } else { onPrompt?(agent, text) }
    }

    /// Builds the field: the default agent's icon and the text, where Return starts the agent with the text. Make sits
    /// in the field's foot, under a line, and each chip fills the field.
    private func promptField() -> NSView {
        prompt.onReturn = { [weak self] typed in
            let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            if let self, !text.isEmpty { onPrompt?(def, text) }
        }
        let side = TextSize.of(Metrics.appIcon)   // an agent in a row
        let icon = NSImageView(image: app.catalog.icon(def, size: side) ?? NSImage())
        let row = NSStackView(views: [icon, prompt])
        row.spacing = Metrics.gapWide
        row.alignment = .top
        icon.widthAnchor.constraint(equalToConstant: side).isActive = true
        icon.heightAnchor.constraint(equalToConstant: side).isActive = true
        return Self.field(row, MakeChips { [weak self] k in self?.draftMake(k) })
    }

    /// The field's box: `top` over a line, and Make's chips at its foot, all in from its edges as far as the text.
    static func field(_ top: NSView, _ make: MakeChips) -> NSView {
        let line = NSBox()
        line.boxType = .separator
        let column = NSStackView(views: [top, line, make])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = Metrics.gapWide
        column.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.gapWide, right: Metrics.inset)
        let box = StartBox(radius: Metrics.radiusLG)   // the prompt's field
        box.pin(column)
        for part in [top, line, make] {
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

    static func padded(_ content: NSView) -> NSView {
        let stack = NSStackView(views: [content])
        let gap = Metrics.gapWide
        stack.edgeInsets = NSEdgeInsets(top: gap, left: headInset, bottom: gap, right: headInset)
        return stack
    }
}
