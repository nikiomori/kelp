// A sidebar row's marks: the folder's changes, the PR and CI badges, and an agent's icon, face, state and chip.
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension SidebarCell {
    /// Shows the chat's agent's logo in the slot: in colour while the agent is loaded, grey and faded while it is
    /// paused, so what's unloaded reads at a glance.
    func showIcon(_ session: Session) {
        let image = app.catalog.icon(session.agent, size: 16), paused = session.status == .paused
        face.image = paused ? image.map(app.agentIcons.grey) : image
        face.alphaValue = paused ? Self.pausedLogo : 1
        face.toolTip = app.catalog.name(session.agent)
    }
    /// How much of a paused agent's grey logo shows: about as much as of its name (`InkShade.dim`).
    static let pausedLogo: CGFloat = 0.8

    /// Puts the logo in the middle of the slot.
    func lead() -> NSView {
        let view = NSView()
        face.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(face)
        NSLayoutConstraint.activate([
            face.widthAnchor.constraint(equalToConstant: AgentFace.side),
            face.heightAnchor.constraint(equalToConstant: AgentFace.side),
            face.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            face.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            view.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            view.heightAnchor.constraint(equalToConstant: Metrics.iconSlot)
        ])
        return view
    }

    /// The chats under `node`: those of its own screen first, then those of its groups.
    static func chats(under node: SidebarController.Node, _ app: AppModel) -> [Session] {
        node.children.flatMap { $0.children.isEmpty ? [$0] : $0.children }
            .compactMap { if case .agent(let id) = $0.kind { app.session(id) } else { nil } }
    }

    /// VoiceOver reads the row as one sentence: "Fix login, needs your input, Asks: may I run npm test?, Atlas, now",
    /// not its mark, name, line and time one by one.
    func speak(_ session: Session) {
        let project = app.projectName(app.worktree(session.worktreeId)?.repoId)
        let line = askShown.isEmpty ? nil : askSpoken, quiet = muted.isHidden ? nil : muted.toolTip
        let profile = profileMark.isHidden ? nil : profileMark.toolTip
        let shared = sharedMark.isHidden ? nil : sharedMark.toolTip
        let state = session.answeredAtWork ? Session.answeredWords : session.shownStatus.words
        let words = [
            title.whole ?? title.stringValue, state, line, quiet, project, profile, shared, finishedMark.toolTip
        ]
        say(words + [trailing.stringValue])
        for part in [title, ask, trailing] as [NSView] { part.setAccessibilityElement(false) }
    }

    /// Makes the row one sentence for VoiceOver, of the parts it has. A project's row says its name and its tooltip
    /// with this. On a project's and a group's row the name stays a field of its own, because it is renamed in place.
    func say(_ parts: [String?]) {
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// A group's row as a sentence: "feat, Branch, 2 chats". The count is the one the row shows while it is open.
    func speakGroup(onBranch: Bool) {
        let chats = node.children.isEmpty ? nil : String(localized: "\(node.children.count) chats")
        say([title.stringValue, onBranch ? String(localized: "Branch") : String(localized: "Group"), chats])
    }

    /// On a row of Chats, which lists every profile's chats, the mark of the profile the chat runs as, in its colour,
    /// so a chat on another profile's accounts is told apart. The default profile's chats have none.
    func showProfile(_ session: Session) {
        let runsAs = owner?.holdsChats == true ? app.arrangement.profile(of: session) : nil
        let profile = runsAs?.isDefault == true ? nil : runsAs
        profileMark.isHidden = profile == nil
        profileMark.image = profile?.glyph
        profileMark.contentTintColor = profile?.hue.color
        profileMark.toolTip = profile.map { String(localized: "Profile: \($0.title)") }
    }

    /// The mark of a chat that a link shows to others. It stays at rest too: a chat left open must not go unnoticed.
    func showShared(_ session: Session) {
        sharedMark.toolTip = ChatSharing.of(app).tip(session.id)
        sharedMark.isHidden = sharedMark.toolTip == nil
    }

    /// The green tick of a chat that is finished and waits for the user to close it or keep it open.
    func showFinished(_ session: Session) {
        finishedMark.isHidden = session.finishedAt == nil
        let base = app.repo(app.worktree(session.worktreeId)?.repoId)?.baseBranch ?? "main"
        finishedMark.toolTip = finishedMark.isHidden ? nil : String(localized: "In \(base)")
    }

    /// Shows a chip for the goal the agent works toward, or else for what runs beside it (as on its tab), or else for
    /// the machine it runs a command in (`kelp vm run`). The chip has no words, because a name and a chip shared the
    /// same points, and a command mostly ended before it could be read. The tooltip and the card say them.
    func showChip(_ session: Session) {
        let beside = session.aside.count,
            mark = beside == 0 ? app.extensions.rowMarks(.agent(session.id)).first(where: { $0.place == .chip }) : nil
        // Beside the dots there's no room for both the chip and the name, so the chip hides and the card lists what it
        // says.
        // Like the other marks, it shows only under the pointer.
        chip.isHidden = !hovering || !family.isHidden || (session.goal == nil && beside == 0 && mark == nil)
        if let goal = session.goal {
            chip.show("scope")
            chip.toolTip = String(localized: "Goal: \(goal)")
        } else {
            chip.show(mark?.symbol ?? "terminal", count: beside)
            chip.toolTip = mark?.tip ?? session.backgroundTip
        }
        chip.setAccessibilityLabel(chip.toolTip)
    }
}

extension SidebarCell {
    /// The folder this row stands for, if any (GitFolders.folder), whose marks it shows: a project's own folder on
    /// the project's row, or on its own screen's row once that has one; a screen's on its branch, on the row of the
    /// chat alone in it too; a chat's own branch (SidebarItem.branch).
    var folder: Worktree? {
        switch node.kind {
        case .project(let id):
            node.children.contains { $0.kind == .workspace(node.workspace ?? "") } ? nil : app.gitFolder(project: id)
        case .workspace(let id): if isOwnScreen { app.worktree(id) } else { app.gitFolder(workspace: id) }
        case .agent: node.aloneIn.flatMap { app.gitFolder(workspace: $0) } ?? app.gitPlace(node.branch)
        case .host, .parked, .files, .file, .pages, .page, .older, .screen: nil
        }
    }
    /// On a chat's row, the changes open on the chat's screen: its branch has no row, so a screen of its own would
    /// leave the list with nothing selected.
    @objc func openChanges() {
        guard let folder else { return }
        let chat = if case .agent(let id) = node.kind { app.session(id)?.worktreeId } else { nil as String? }
        app.workbench.open(TabURI.diff(folder.id), workspace: chat ?? folder.id)
    }
    /// Opens the PR's tab, and with ⌘ held its page in the browser. A ⌘-click on the CI mark opens the run's page
    /// the same way (`FolderCI.open`).
    @objc func openPR() {
        guard let folder, let mark = app.extensions.all.ci?.pr(folder.id) else { return }
        if EditorArea.commandClick, let page = mark.page { return PreviewLinks.openOutside(page) }
        app.workbench.open(mark.uri, workspace: folder.id)
    }
    @objc func openCI() { if let folder { app.extensions.all.ci?.open(folder.id) } }
    /// The tooltip's line for a ⌘-click on the PR and CI marks.
    static var onGitHub: String { String(localized: "⌘-click: open on \("GitHub")") }

    /// The stack shows a badge only when there's something to say, and drops it first when the row is narrow.
    func updateBadges() {
        let badgeFolder = app.settings[SettingKeys.gitBadges] ? folder : nil,
            stats = badgeFolder.flatMap { app.gitState.stats($0.id) }
        let changeCounts = GitFolders.changes(stats)
        let prBadge = badgeFolder.flatMap { app.extensions.all.ci?.pr($0.id) }
        let sharedTip = badgeFolder.flatMap { GitFolders.sharedTip(app.gitState.shared($0.id)) }
        counts = changeCounts
        shares = sharedTip != nil
        showChanges()
        if changeCounts != nil || sharedTip != nil {
            let counted = stats.map {
                String(localized: "+\($0.totalAdded) −\($0.totalRemoved) not committed yet — click for the changes")
            }
            changes.toolTip = [sharedTip, changeCounts == nil ? nil : counted].compactMap { $0 }.joined(separator: "\n")
            changes.setAccessibilityLabel(changes.toolTip)
        }
        // A chat's own branch with no PR yet shows the branch, with the commits it holds, in the PR's place.
        let branch = prBadge == nil && badgeFolder != nil && node.branch != nil ? badgeFolder : nil
        pr.action = branch == nil ? #selector(openPR) : #selector(openChanges)
        // Bare, as the changes dot is: a plate would make it read as a PR's number, and take a name's room.
        pr.restFill = branch == nil ? .fillRest : nil
        pr.padding = branch == nil ? Metrics.gap : Metrics.iconGap
        if let prBadge {
            pr.attributedTitle = prBadge.title
            pr.toolTip = prBadge.tip + "\n" + Self.onGitHub
            pr.setAccessibilityLabel(prBadge.tip)
        } else if let branch {
            // Under the pointer the mark spells its branch out, as the changes dot spells its counts; the chat's card
            // says the rest.
            let commits = app.gitState.ownWork(branch.id)?.commits ?? 0
            let title = NSMutableAttributedString(
                attributedString: .signed(
                    "arrow.triangle.branch", commits > 0 ? commits : nil, size: TextSize.caption,
                    color: .secondaryLabelColor))
            if spelling === pr {
                title.append(
                    NSAttributedString(
                        string: " " + branch.branch,
                        attributes: [.font: NSFont.ui(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor])
                )
            }
            pr.attributedTitle = title
            pr.toolTip = nil
            pr.setAccessibilityLabel(
                String(localized: "This chat works on its own branch, \(branch.branch) — click for its changes"))
        }
        let state = folder.flatMap { app.extensions.all.ci?.row($0.id) }
        ciMark.state = state
        ci.toolTip = folder.flatMap { app.extensions.all.ci?.line($0.id) }.map {
            [$0, String(localized: "Click to open CI Runs"), Self.onGitHub].joined(separator: "\n")
        }
        ci.setAccessibilityLabel(ci.toolTip)
        hasBadge = (changeCounts != nil || sharedTip != nil, prBadge != nil || branch != nil, state != nil)
        fitBadges()
    }
    /// Shows the changes as a quiet dot at rest. Under the pointer it shows the counts on a pill, as the PR's number is
    /// shown, because bare counts read as part of the name.
    func showChanges() {
        let full = spelling === changes ? counts.map(Self.centred) : nil, title = full ?? Self.dot(shared: shares)
        if changes.attributedTitle != title { changes.attributedTitle = title }
        changes.padding = full == nil ? Metrics.iconGap : Metrics.gap
        changes.restFill = full == nil ? nil : .fillRest
    }
    /// `text` in the middle of its pill. The counts' own style (one line, cut short) lines them up on the left, which
    /// drew them against the pill's left end with both sides' room on the right.
    static func centred(_ text: NSAttributedString) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.setParagraphStyle(.truncatingTail)
        style.alignment = .center
        let centred = NSMutableAttributedString(attributedString: text)
        centred.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: centred.length))
        return centred
    }

    /// The grey changes dot, `Dot`'s size drawn in the badge's title, two dots 2 pt apart when another folder changes
    /// the same files. That is a state to see, not a call to answer, so its form tells it, not orange. It is drawn
    /// (`circle.fill`), not a typed "•", so it is round and the same size in every look's typeface. The window bar's
    /// branch shows it too. One string per kind is kept while the font stays, so a row that redraws with no change
    /// doesn't take a new title.
    static func dot(shared: Bool) -> NSAttributedString {
        let font = NSFont.ui(TextSize.row, weight: .semibold)
        if let made = madeDots[shared], made.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == font {
            return made
        }
        let size = TextSize.of(Metrics.dot), text = NSMutableAttributedString()
        for _ in 0..<(shared ? 2 : 1) {
            let dot = NSTextAttachment()
            dot.image = NSImage.symbol("circle.fill").withSymbolConfiguration(
                .init(pointSize: Metrics.iconTiny, weight: Metrics.iconWeight))
            // On the letters' middle: an attachment stands on the baseline otherwise.
            dot.bounds = NSRect(x: 0, y: (font.capHeight - size) / 2, width: size, height: size)
            text.append(NSAttributedString(attachment: dot))
        }
        if shared { text.addAttribute(.kern, value: Metrics.iconGap, range: NSRange(location: 0, length: 1)) }
        text.addAttributes(
            [.font: font, .foregroundColor: NSColor.secondaryLabelColor],
            range: NSRange(location: 0, length: text.length))
        madeDots[shared] = text
        return text
    }
    private static var madeDots: [Bool: NSAttributedString] = [:]

    /// A view's width in the row: its fitting size, not its intrinsic size. The slot and the "+" are sized by
    /// constraints and have no intrinsic width, so with the intrinsic size the name lost their room to the marks
    /// ("K…"), and a label's own constraints make it wider than its text. The fitting size lays the view out in an
    /// engine of its own, most of a row's update, so a view with an intrinsic size is measured again only once that
    /// changes, and one whose width is set outright isn't measured.
    func width(of view: NSView) -> CGFloat {
        // A width set outright (the slot's) is the width. Only a constraint made as one: AppKit's own for a label's
        // text are subclasses, and the label's frame adds to them.
        if let set = view.constraints.first(where: {
            type(of: $0) == NSLayoutConstraint.self && $0.isActive && $0.firstItem === view
                && $0.firstAttribute == .width && $0.secondItem == nil
                && $0.relation == .equal && $0.priority == .required
        }) {
            return set.constant
        }
        let intrinsic = view.intrinsicContentSize
        guard intrinsic.width != NSView.noIntrinsicMetric else { return view.fittingSize.width }
        if let known = measured[ObjectIdentifier(view)], known.intrinsic == intrinsic { return known.width }
        let width = view.fittingSize.width
        measured[ObjectIdentifier(view)] = (intrinsic, width)
        return width
    }

    /// Shows the badges only while the name fits beside them, so they step aside before the name truncates. Left to
    /// itself, the stack squeezes the name instead ("kdrde…  +2 −1").
    func fitBadges() {
        rowStack.place(rowParts)
        guard rowParts.contains(changes) else { return }
        // The chip and a built-in's button come under the pointer as the git marks do, so they too show only beside the
        // whole name: squeezed, the name dropped words as the pointer passed.
        let own: [NSView] = if case .agent = node.kind { [markButton, chip] } else { [] }
        let fitted = own + [changes, pr, ci]
        // At rest the names are all the list says, and nothing is measured.
        guard hovering else { return fitted.forEach { show($0, false) } }
        let others = rowParts.filter { view in !view.isHidden && !fitted.contains { $0 === view } }
        var room = bounds.width - 2 - others.reduce(0) { $0 + width(of: $1) + rowStack.spacing }
        let gap = rowStack.spacing
        // A project's + counts at rest too, so the pointer changes only where the marks stand, not which of them show:
        // counted only while it showed, a logo dropped out under the pointer.
        if let add, add.isHidden { room -= width(of: add) + gap }
        // A badge's width is asked for only when the row has the badge, as working it out takes a button's layout.
        func take(_ badge: NSView, _ has: Bool, _ need: @autoclosure () -> CGFloat) {
            guard has else { return show(badge, false) }
            let need = need(), fits = room >= need + gap || badge === spelling
            if fits { room -= need + gap }
            show(badge, fits)
        }
        // Room goes first to the agent's own marks, then to what stays longest: a failed CI, the changes, the PR.
        for mark in own where !mark.isHidden { take(mark, true, width(of: mark)) }
        take(ci, hasBadge.ci, ci.intrinsicContentSize.width + ciMark.overhang)
        // On a chat, its branch's mark (or its PR) is what the row is about, so it keeps its room before the dot.
        if case .agent = node.kind {
            take(pr, hasBadge.pr, pr.intrinsicContentSize.width)
            let prShows = !hasBadge.pr || shows(pr)
            take(changes, hasBadge.changes && prShows, changes.intrinsicContentSize.width)
        } else {
            take(changes, hasBadge.changes, changes.intrinsicContentSize.width)
            take(pr, hasBadge.pr, pr.intrinsicContentSize.width)
        }
    }
    /// Whether the row shows `mark` now: it has it, and room for it.
    func shows(_ mark: NSView) -> Bool {
        mark.superview === rowStack && !mark.isHidden && rowStack.visibilityPriority(for: mark) == .mustHold
    }
    /// The git marks step out by their priority once they are in the stack, as the chip and the button do.
    private func show(_ mark: NSView, _ on: Bool) {
        if on, mark.superview == nil {
            mark.isHidden = false
            rowStack.place(rowParts)
        }
        if mark.superview != nil { rowStack.setVisibilityPriority(on ? .mustHold : .notVisible, for: mark) }
    }
}
