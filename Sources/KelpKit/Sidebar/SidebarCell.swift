import AppKit
import Core
import DesignKit
import WorkbenchKit

/// One row of the sidebar. `update()` re-reads the model, so a status change doesn't rebuild the outline.
@MainActor
final class SidebarCell: NSTableCellView {
    /// How far a row's content (a project's icon first) stands in from the cell's edge.
    static let lead: CGFloat = 2
    let node: SidebarController.Node
    weak var owner: SidebarController?
    let app: AppModel
    /// The colours and font the row is drawn in (`SidebarInk`), as they were when the row was made.
    let ink: SidebarInk
    /// The colour the name says its state in (`paint`), before the row you're on lights a grey one.
    var nameInk: NSColor?
    /// While the pointer rests on another chat, this row is grey (`showLight`).
    var outOfLight = false
    /// True for a chat on screen in another pane, which gets a dotted line under its name (`showUnderline`).
    var onScreen = false { didSet { if onScreen != oldValue { showUnderline() } } }
    /// The line under the name (`showUnderline`).
    let underline = CAShapeLayer()
    /// True while the line under the name runs out, after the row stopped being the one you're on (`moveUnderline`).
    var leaving = false
    /// True while a band crosses the name (`paint`): the chat works.
    var shimmering = false
    /// The old name and the pen while a new state is written into the name (`writeIn`).
    let pen = InkPen()
    let icon = NSImageView()
    /// A layer behind the slot in the project's colour. It lights up while the pointer is over the project's group
    /// (in the Icon style, see `glowIcon`).
    private let glow = CALayer()
    private var glowColor: ProjectColor?
    func glowIcon(_ on: Bool) {
        guard let glowColor else { return }
        ProjectIcon.glow(glow, color: glowColor, on)
    }
    let title = RowLabel(labelWithString: "")
    /// The label on the right. It shows how long a chat has waited for you ("4m"), or on a folded row how many more of
    /// its chats have something going on ("+2").
    let trailing = RowLabel(labelWithString: "")
    /// The logo of the chat's agent, with a mark in its corner when the chat asks, failed or is done and unseen. It
    /// sits in the slot, so the name starts where the project's name does.
    let face = AgentFace()
    /// The row's parts from left to right, and the stack with those it has shown (`NSStackView.place`): most rows never
    /// show most of theirs, some thirty views of a chat's.
    private(set) var rowParts: [NSView] = []
    let rowStack = NSStackView()
    /// The first thing in every row, all in one column. At rest it says what the row is: an agent's mark (the column
    /// people scan to see who needs them), a project's icon, or a group's. Under the pointer it becomes the row's own
    /// action (`action`), like the slot on a tab. It is kept even when empty, so the names line up.
    let slot = NSView()
    /// What the slot shows at rest.
    weak var rest: NSView?
    /// The small button on a row: a chat's ✕, or the fold of a project or a group. It is 16 pt and round, as on a tab,
    /// and clicks a little outside it still reach it.
    lazy var action = PointerButton.slot { [weak self] in self?.acted() }
    /// Waits a moment after the pointer arrives, so moving across the list doesn't make the marks people read blink.
    let reveal = Debounce()
    /// A crossed-out bell after the name of a muted row. It goes on the row that was muted (`Mutes`), not on the rows
    /// inside it. A click unmutes the row, as the hover card's Unmute does.
    lazy var muted: PointerButton = {
        let button = PointerButton(image: .symbol("bell.slash", String(localized: "Notifications muted"))) {
            [weak self] in
            guard let self else { return }
            app.arrangement.mute(node.muteIds, until: nil)
        }
        button.radius = nil
        button.symbolConfiguration = .chrome(Metrics.iconSmall)
        button.contentTintColor = .secondaryLabelColor
        button.setAccessibilityLabel(String(localized: "Unmute"))
        button.isHidden = true
        return button
    }()
    /// At the end of a row in Chats, the mark of the profile the chat runs as (`showProfile`).
    lazy var profileMark = NSImageView()
    /// The last mark of a chat that a link shows to others, for as long as the link works (`ChatSharing`).
    lazy var sharedMark: NSImageView = {
        let mark = NSImageView(image: .symbol("smallcircle.filled.circle"))
        mark.symbolConfiguration = .chrome(Metrics.iconSmall)
        mark.contentTintColor = .secondaryLabelColor
        mark.isHidden = true
        return mark
    }()
    /// A green tick on a finished chat, whose goal's task is in the base branch (`showFinished`).
    lazy var finishedMark: NSImageView = {
        let mark = NSImageView(image: .symbol("checkmark"))
        mark.symbolConfiguration = .chrome(Metrics.iconSmall)
        mark.contentTintColor = .textGreen
        mark.isHidden = true
        return mark
    }()
    /// Shown on a project whose folder is gone: "Folder missing" in orange, because it waits for you, on the grey plate
    /// of a worded button, because words without one don't read as a button. A click asks where the folder went.
    lazy var locate: PointerButton = {
        let button = PointerButton { [weak self] in
            guard let self, case .project(let id) = node.kind, let repo = app.repo(id) else { return }
            WorkspaceActions(app).relocate(repo)
        }
        button.attributedTitle = NSAttributedString(
            string: String(localized: "Folder missing"),
            attributes: [.font: NSFont.ui(TextSize.caption), .foregroundColor: NSColor.textOrange])
        button.radius = Metrics.radiusXS
        button.padding = Metrics.gap
        button.restFill = .fillRest
        button.toolTip = String(localized: "Locate…")
        button.isHidden = true
        return button
    }()
    /// The line under a chat that asks or failed: the question or what went wrong (Settings › Appearance › What agents
    /// ask). The name's colour says which, so the line has no word for it.
    let ask = NSTextField(labelWithString: "")
    var rowY: NSLayoutConstraint?
    /// What the second line shows, empty while there is none (`setAsk`).
    var askShown: [String] = []
    /// The second line as VoiceOver reads it, with the word its colour says ("Asks: may I run npm test?").
    var askSpoken: String?
    /// What the agent works on by itself: its /goal, or a command it started in the background.
    let chip = Chip()
    /// On an agent's row, a badge for the agents it started.
    lazy var family: ChildrenBadge = {
        let badge = ChildrenBadge()
        badge.onClick = { [weak owner, node] in owner?.openCard(node) }
        return badge
    }()
    /// On an agent's row, a button mark that a built-in adds (for example, for the page the agent drives).
    /// `buttonMark` is the mark it shows (`showMarkButton`).
    lazy var markButton = Self.markButton(self)
    var buttonMark: RowMark?
    var add: NSButton?
    /// What each view beside the marks measured, by the intrinsic size it had then (`width(of:)`).
    var measured: [ObjectIdentifier: (intrinsic: NSSize, width: CGFloat)] = [:]
    /// The Remove button on a group whose branch holds nothing of its own and has no agents on it, so the group can
    /// simply go (`showGroupLine`).
    lazy var remove: TextButton = {
        let button = TextButton(String(localized: "Remove")) { [weak self] in
            guard let self, case .workspace(let id) = node.kind, let worktree = app.worktree(id) else { return }
            WorkspaceActions(app).close(worktree)
        }
        button.toolTip = String(localized: "Everything on this branch is on another branch or a remote too")
        button.isHidden = true
        return button
    }()
    /// A group's grey line beside its name (`showGroupLine`).
    let detail = NSTextField(labelWithString: "")
    /// On a web page's row, or the row that folds them, the logo of the agent that has the page.
    lazy var driver = NSImageView()
    /// On a web page's row, its speaker, which a click mutes and unmutes. The row that folds them shows the same mark
    /// with no click of its own (`heard`).
    lazy var speaker = PointerButton(frame: .zero)
    lazy var heard = NSImageView()
    /// On the row of a screen's open files or pages, the chevron after the count, which says whether they show.
    let chevron = NSImageView()
    /// On an empty group's row, the hourglass that counts down the last of its time (`showCountdown`).
    let hourglass = NSImageView()
    /// The hourglass symbol on show, so the sand runs out once, when it changes.
    var sand: String?
    /// Whether the chevron last showed the row folded. When this changes, the chevron turns instead of switching.
    var shownFolded: Bool?
    var hovering = false
    /// True when the row is the one you're on (or one of those picked), which has a line under its name.
    /// True while the pointer is over the row (or its menu is open, or a count over the list points at it): a grey name
    /// comes up to full ink (`showRaised`), as no fill marks the row.
    var raised = false { didSet { if raised != oldValue { showRaised() } } }
    var selected = false {
        didSet {
            guard selected != oldValue else { return }
            leaving = !selected && !underline.isHidden && window != nil && !Motion.reduced
            update()
            moveUnderline(selected: selected)
        }
    }
    /// Badges on rows that stand for a folder: uncommitted changes, the PR, and the PR's CI. The changes badge is a
    /// quiet dot, as on the title bar's branch, with the counts in its tooltip (from GitFolders; the CI is from
    /// FolderCI). When the row is short of room, the dot goes first and the CI mark goes last.
    let changes = PointerButton(frame: .zero), pr = PointerButton(frame: .zero),
        ci = PointerButton(frame: .zero)
    let ciMark: CIMarkSlot
    var hasBadge = (changes: false, pr: false, ci: false)
    /// "+610 −23", shown in place of the dot while the pointer is on it.
    var counts: NSAttributedString?
    /// The git mark under the pointer, which spells out its meaning in words while hovered (`spell`).
    weak var spelling: NSView?
    /// True when another folder of the project changes some of the same files. The dot is then doubled
    /// (`GitFolders.shared`).
    var shares = false

    init(node: SidebarController.Node, owner: SidebarController) {
        self.node = node
        self.owner = owner
        app = owner.app
        ink = owner.ink ?? .of(owner.app)
        ciMark = CIMarkSlot(owner.app)
        super.init(frame: .zero)
        title.lineBreakMode = .byTruncatingTail
        title.onWords = { [weak self] in self?.needsLayout = true }   // the shimmer and the underline follow
        title.font = ink.font
        trailing.font = ink.font
        trailing.textColor = ink(.faint)
        trailing.lineBreakMode = .byTruncatingTail
        // Not the cell's textField: the source list would restyle it, drawing a project's name as a grey group heading
        // and a selected row's name in bold, near what here means "something new". Type-select reads the name from the
        // controller instead.
        textField = nil
        switch node.kind {
        case .project(let id):
            // Styled as the project's name, not as a section label, because what is under it belongs to the project.
            // It is in the regular weight, as every name is: a heavier one means news (`showQuiet`).
            let button = Self.newChatButton { [weak owner] in owner?.newChat(id) }
            add = button   // shown on hover, like Finder's sidebar
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
            icon.heightAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
            fillSlot(icon)
            slot.wantsLayer = true
            glow.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
            slot.layer?.insertSublayer(glow, at: 0)
            icon.contentTintColor = ink(.dim)
            layout(row: [slot, title, muted, trailing, changes, pr, ci, locate, button])
        case .workspace:
            // A group is a row like any other, with its contents a step further in, because a heading didn't show
            // where the group ended.
            styleLine()
            icon.symbolConfiguration = .chrome()
            fillSlot(icon)
            hourglass.symbolConfiguration = .chrome(Metrics.iconSmall)
            hourglass.contentTintColor = ink(.dim)
            hourglass.isHidden = true
            layout(row: [slot, title, detail, muted, trailing, changes, pr, ci, remove, hourglass])
        case .agent:
            chip.isHidden = true
            styleLine()
            fillSlot(lead())
            action.image = .symbol("xmark", String(localized: "Close Chat"))
            action.toolTip = String(localized: "Close Chat")
            // A chat on its own branch shows that branch's marks, as a screen on a branch does.
            layout(row: [
                slot, title, detail, muted, chip, family, markButton, changes, pr, ci, trailing, finishedMark,
                profileMark, sharedMark
            ])
        case .files: layoutFiles()
        case .older: layoutOlder()
        case .file: layoutFile()
        case .pages: layoutPages()
        case .page: layoutPage()
        case .screen(let uri): layoutScreen(uri)
        case .host, .parked: break   // these are a server's header (ServerCards) and the parked heading
        }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // The name takes the room up to what's on the right. There are no spacer views, because their spacing on both
        // sides read as a gap.
        title.setContentHuggingPriority(.init(2), for: .horizontal)
        // The badges fill grey under the pointer and spring when clicked, as chips do. "+610 −23" and "#3" sit on a
        // pill, as counts do in Source Control's sections, because bare they read as part of the name.
        for badge in [changes, pr, ci] {
            badge.linesUpDrawn = true   // the row's marks end on one line, whichever is last
            badge.radius = badge === pr ? nil : Metrics.radiusXS
            badge.padding = badge === pr ? Metrics.gap : Metrics.iconGap
            badge.restFill = badge === pr ? .fillRest : nil
            badge.target = self
        }
        for badge in [changes, ci, pr] { badge.onHover = { [weak self, weak badge] in self?.spell(badge, $0) } }
        changes.action = #selector(openChanges)
        pr.action = #selector(openPR)
        ci.action = #selector(openCI)
        ci.image = CIMarkSlot.room()
        ci.imagePosition = .imageOnly
        ci.addSubview(ciMark.view)
        NSLayoutConstraint.activate([
            ciMark.view.centerXAnchor.constraint(equalTo: ci.centerXAnchor),
            ciMark.view.centerYAnchor.constraint(equalTo: ci.centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { showHoverControls(true) }
    override func mouseExited(with event: NSEvent) { showHoverControls(false) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if !action.isHidden, actionArea.contains(convert(point, from: superview)) { return action }
        return super.hitTest(point)
    }

    func layout(row: [NSView]) {
        rowParts = row
        for part in row where part !== slot && part !== title && part !== chevron { part.isHidden = true }
        rowStack.spacing = Metrics.gap
        rowStack.alignment = .centerY
        rowStack.detachesHiddenViews = true
        rowStack.place(rowParts)
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowStack)
        // The row is as tall as the + that appears on hover. When the row grew to fit the +, its content rose and
        // fell back.
        rowStack.heightAnchor.constraint(greaterThanOrEqualToConstant: Metrics.iconButton).isActive = true
        let centerY = rowStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        rowY = centerY
        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.lead),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor), centerY
        ])
    }

    override func setFrameSize(_ size: NSSize) {
        let old = frame.width
        super.setFrameSize(size)
        if size.width != old { fitBadges() }
    }
    /// The shimmer's band and the line under the name follow the name's width.
    override func layout() {
        super.layout()
        CATransaction.still {
            title.refitShimmer()
            if pen.layer.superlayer != nil { pen.layer.frame = title.convert(title.bounds, to: self) }
        }
        showUnderline()
    }

    func update() {
        defer {
            trailing.isHidden = trailing.stringValue.isEmpty   // an empty label would still take its spacing
            rowStack.place(rowParts)
            if hovering { fitBadges() }   // the name or a mark under the pointer changed, and with it the room
        }
        outOfLight = outsideLight
        let mutedUntil = app.arrangement.mutedUntil(node.muteIds)
        muted.isHidden = mutedUntil == nil
        muted.toolTip = mutedUntil.map(Mutes.line)
        updateBadges()
        if case .agent = node.kind {} else { title.showWords(nil) }   // a reused row that showed a chat
        switch node.kind {
        case .project(let id):
            let repo = app.repo(id)
            let missing = repo.map { app.missingFolders.contains($0.path) } ?? false
            glowColor = repo.flatMap { app.arrangement.iconColor(folder: $0.path) }
            if glowColor == nil { glow.shadowOpacity = 0 }
            if let repo, !missing, NoProject.holds(repo) {
                showChatsIcon()
            } else if let repo, !missing {
                // A quiet project's colour glows only under the pointer (`glowIcon`), and while it is being picked.
                ProjectIcon.show(
                    repo.path, in: icon, app: app, grey: isQuiet,
                    glows: !isQuiet || app.arrangement.colorPreview?.project == id)
            } else {
                icon.image = missing ? .symbol("questionmark.folder") : nil
            }
            icon.contentTintColor = ink(.dim)
            // Leave the name alone during a rename, because a status change re-reads the row. A remote project's
            // server heads its card, so the name leaves the server out.
            if !title.isEditable {
                title.stringValue = owner?.projectHosts[id] == nil ? app.projectName(id) ?? "" : repo?.name ?? ""
            }
            toolTip =
                missing
                ? String(localized: "\(repo?.path ?? "") isn’t there anymore. Right-click › Locate… if it moved.")
                : repo.map(app.projectPlaceAndBranch)
            say([title.stringValue, toolTip])
            // The agents' own rows and the line above the projects show who needs you. When the project is folded,
            // its row sums them up.
            locate.isHidden = !missing
            // Folded, a project with one screen says what its chats do; one with more leaves that to its screens.
            let folded = owner?.isCollapsed(node) == true
            showFolded(folded ? node.hidden.compactMap(app.session) : [])
            showQuiet(folded: folded)
            fitBadges()
            showFold()
        case .workspace(let id):
            guard let worktree = app.worktree(id) else { return }
            // The project's own screen, which has a row once the project has others, is named by its folder's branch,
            // as the window bar names it.
            let own = isOwnScreen
            title.stringValue =
                own && (worktree.note.isEmpty || worktree.isUnnamed)
                ? app.gitState.branch(id) ?? worktree.branch : worktree.displayName
            // A branch splits the code and a group splits the screen, so the icon in the slot always tells them apart.
            let onBranch = worktree.path != app.repo(worktree.repoId)?.path
            icon.image = Self.groupIcon(onBranch: onBranch, own: own)
            showGroupLine(worktree, onBranch: onBranch)
            showFold()
            // When the workspace is expanded, its agents show their own state. When folded (or in a folded project),
            // its name says what they do.
            let collapsed = owner?.isCollapsed(node) ?? false
            let held = node.hidden.compactMap(app.session)
            showFolded(!held.isEmpty ? held : collapsed ? Self.chats(under: node, app) : [])
            showCountdown(worktree)
            fitBadges()
            toolTip = nil   // the hover card shows the workspace in full
            speakGroup(onBranch: onBranch)
        case .agent(let sid):
            guard let session = app.session(sid) else { return }
            let before = nameBeforeWriting(session)
            showIcon(session)
            onScreen = owner?.onScreen.contains(sid) == true
            title.showWords(app.catalog.displayName(session))
            // The mark on the logo says it's new; a name without one says it itself. Heavier names under each other
            // were a block of bold.
            title.font = session.isNews && Self.corner(session) == nil ? ink.news : ink.font
            face.mark.status = Self.corner(session)
            face.mark.unread = true
            face.mark.follow(session)
            face.cut()
            // How long an agent has waited for you, or has worked without a word, is worth the room. How long the
            // others have been working isn't, so the name gets the room.
            let quiet = session.worksNow ? session.quietSince : nil
            let waited = [.waiting, .error].contains(session.shownStatus) || quiet != nil
            trailing.stringValue =
                waited
                ? shortAgo(quiet ?? session.since)
                : app.arrangement.parked[sid].flatMap { app.arrangement.isParked(sid) ? Parking.until($0) : nil } ?? ""
            // On a narrow sidebar the waited time keeps its room; the rest gives way to the name first.
            trailing.setContentCompressionResistancePriority(waited ? .defaultHigh : .init(240), for: .horizontal)
            alphaValue = app.arrangement.isParked(sid) ? 0.55 : 1   // a parked chat is dimmed, as the canvas draws it
            showMarkButton(sid)
            family.show(
                app.children(of: sid), running: session.runningSubagents, finished: session.finishedSubagents)
            showChip(session)
            showProfile(session)
            showShared(session)
            showFinished(session)
            if let group = app.worktree(node.aloneIn) {
                showGroupLine(group, onBranch: group.path != app.repo(group.repoId)?.path)
            } else {
                detail.isHidden = true
            }
            paint(nameColor(session), shimmer: session.worksNow, quiet: quiet != nil)
            if let before { writeIn(over: before) }
            toolTip = nil
            showAsk(session)
            speak(session)
        case .files: showFiles()
        case .older: showOlder()
        case .file(let id, let uri): showFile(uri, on: id)
        case .pages(let id): showPages(id)
        case .page(let id, let tab): showPage(tab, on: id)
        case .screen(let uri): showScreen(uri)
        case .host, .parked: break
        }
    }

    /// True on the row of a project's own screen (once the project has other screens).
    /// A group's icon: a branch, the project's own screen, or a group.
    static func groupIcon(onBranch: Bool, own: Bool) -> NSImage {
        .symbol(onBranch ? "arrow.triangle.branch" : own ? "macwindow" : "rectangle.stack")
    }

    var isOwnScreen: Bool {
        guard case .workspace(let id) = node.kind else { return false }
        return (owner?.outline.parent(forItem: node) as? SidebarController.Node)?.workspace == id
    }

    /// Starts editing the workspace's name: the title of its own row, or the grey name beside the project's name. With
    /// `project`, it edits the project's own name, without the machine name the project's row may add.
    func beginEditing(delegate: NSTextFieldDelegate, project: Bool = false) {
        if project, case .project(let id) = node.kind { title.stringValue = app.repo(id)?.name ?? "" }
        title.isEditable = true
        title.isSelectable = true
        title.drawsBackground = true
        title.refitShimmer()   // no glint over what is typed
        title.delegate = delegate
        window?.makeFirstResponder(title)
        title.currentEditor()?.selectAll(nil)
    }
}

extension SidebarCell {
    /// Makes a project's "+", hidden until the pointer is on the row. It is small and faint on the row and brighter
    /// under the pointer, because at 13 pt in secondary grey it was the biggest mark in the row.
    fileprivate static func newChatButton(_ action: @escaping () -> Void) -> IconButton {
        let button = IconButton(.symbol("plus"), tip: String(localized: "New Chat"), action: action)
        button.isHidden = true
        button.size = .row
        button.tints = (.tertiaryLabelColor, .secondaryLabelColor)
        button.linesUpDrawn = true
        // A fixed square, whatever room the row's stack had left when the button appeared on hover (without this it
        // came out narrower than tall). The width is the glyph's, which the row lines up; the square is round it.
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: button.intrinsicContentSize.width),
            button.heightAnchor.constraint(equalToConstant: Metrics.iconButton)
        ])
        return button
    }

    /// Styles the line after a group's name: faint, and the first to give way.
    fileprivate func styleLine() {
        icon.contentTintColor = ink(.dim)
        detail.font = ink.font
        detail.textColor = ink(.faint)
        detail.lineBreakMode = .byTruncatingMiddle
        detail.setContentCompressionResistancePriority(.init(240), for: .horizontal)
    }
}

/// The second line: what an agent asks, or what went wrong.
extension SidebarCell {
    /// Adds the second line under the name, for what an agent asks.
    private func addAsk() {
        ask.font = ink.font
        ask.lineBreakMode = .byTruncatingTail
        ask.usesSingleLineMode = true
        ask.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        ask.isHidden = true
        ask.wantsLayer = true   // it fades in and out
        ask.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ask)
        NSLayoutConstraint.activate([
            ask.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            ask.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            ask.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2)
        ])
    }

    /// Shows the second line and moves the name up to make room for it. The outline gives the row its height
    /// (`hasAsk`).
    private func showAsk(_ session: Session) {
        let line = session.rowLine(
            mode: app.settings[SettingKeys.agentDetail], children: app.children(of: session.id),
            back: app.arrangement.parkedBack[session.id], plans: app.extensions.all.plans)
        setAsk(line)
    }

    /// Shows `line` under the name and moves the name up to make room for it. A nil line leaves one line: the old line
    /// fades as the row closes up. What it showed is kept while it shows (`askShown`), so a line fading out counts as
    /// gone.
    private func setAsk(_ line: (prefix: (String, NSColor)?, text: String)?) {
        if line != nil, ask.superview == nil { addAsk() }   // most chats never ask
        let had = !askShown.isEmpty, coming = !had && line != nil, flips = had != (line != nil)
        if line == nil {
            askShown = []
            if window == nil || ask.superview == nil {
                ask.isHidden = true
            } else if flips {
                ask.fadeOut { [weak self] in self?.askShown.isEmpty == false }
            }
        } else {
            ask.isHidden = false
            ask.alphaValue = 1   // also when it comes back while fading out
        }
        // The name moves up as the row opens (in the row's animation group, see `sessionsChanged`), and the line comes
        // a beat after. A reused cell that is being filled shows at once.
        let y = line == nil ? 0 : -TextSize.of(8)
        if flips, window != nil { rowY?.animator().constant = y } else { rowY?.constant = y }
        if coming, window != nil, !Motion.reduced {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.beginTime = CACurrentMediaTime() + Motion.stagger
            fade.fillMode = .backwards
            fade.duration = Motion.fast
            ask.layer?.add(fade, forKey: "opacity")
        }
        guard let line else { return }
        // When the line and the pill are as before (most news doesn't change them), skip styling and measuring again.
        let key = [line.text]
        guard key != askShown else { return }
        // A line that stays and says something new (the agent's next step) changes in place.
        if had, askShown.first != line.text, window != nil { ask.crossfade() }
        askShown = key
        askSpoken = [line.prefix?.0, line.text].compactMap { $0 }.joined(separator: " ")
        let styled = NSMutableAttributedString(
            string: line.text, attributes: [.font: ink.font, .foregroundColor: ink(.line)])
        styled.addAttribute(
            .paragraphStyle, value: NSParagraphStyle.truncatingTail, range: NSRange(location: 0, length: styled.length))
        ask.attributedStringValue = styled
        ask.toolTip = line.text
    }
}

/// A row's label that does nothing when it is set to the text it already shows. A field that is set again measures
/// itself and lays out its row anew, and rows are set again on every agent's news.
/// A row's name. A chat's is shown by whole words (`showWords`), as on its tab.
final class RowLabel: WordsLabel {
    override var stringValue: String {
        get { super.stringValue }
        set { if newValue != super.stringValue { super.stringValue = newValue } }
    }
    override var font: NSFont? {
        get { super.font }
        set { if newValue != super.font { super.font = newValue } }
    }
    override var textColor: NSColor? {
        get { super.textColor }
        set { if newValue != super.textColor { super.textColor = newValue } }
    }
}
