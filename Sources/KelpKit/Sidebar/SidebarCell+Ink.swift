// A sidebar row's name in ink: its colour says the chat's state, a band crosses it while the chat works, and a line
// under it marks the row you're on (solid) or a chat on screen in another pane (dotted).
import AppKit
import Core
import DesignKit

extension SidebarCell {
    /// The colour a chat's name says its state in: orange while it asks, red when it failed, blue when it has answered
    /// and its work still runs, grey while it is paused or waits for its limit's reset to go on, and the ink otherwise.
    /// Work is the light (`paint`), and news without a mark on the logo is a step heavier.
    func nameColor(_ session: Session) -> NSColor { Self.nameColor(session, ink) }
    static func nameColor(_ session: Session, _ ink: SidebarInk) -> NSColor {
        switch session.shownStatus {
        case .waiting: SidebarInk.asks
        case .error: SidebarInk.failed
        case .working where session.answeredAtWork: SidebarInk.answered
        case .paused where !session.showsInterrupted: ink(.dim)
        case .done where session.limitHit != nil && session.continueAt != nil: ink(.dim)
        default: ink(.full)
        }
    }

    /// The state that earns a chat a mark on its logo (`Session.cornerStatus`).
    static func corner(_ session: Session) -> AgentStatus? { session.cornerStatus }

    /// The chats that have something going on (a corner mark, or work), most pressing first: a question or a
    /// failure, then news, then work.
    static func pressing(_ chats: [Session]) -> [Session] {
        let rank: (Session) -> Int = { [.waiting, .error].contains($0.shownStatus) ? 0 : corner($0) != nil ? 1 : 2 }
        return chats.filter { corner($0) != nil || $0.shownStatus == .working }.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// Paints a folded row's name as its most pressing chat's: orange or red when one asks or failed, the shimmer
    /// while one works, else blue when one has answered and its work runs. "+2" after it counts the other chats that
    /// have something going on.
    func showFolded(_ chats: [Session]) {
        let live = chats.filter { Self.corner($0) != nil || $0.shownStatus == .working }
        let top = live.first { [.waiting, .error].contains($0.shownStatus) }
        let works = live.contains(where: \.worksNow)
        let said = top ?? (works ? nil : live.first(where: \.answeredAtWork))
        paint(said.map(nameColor) ?? ink(.full), shimmer: top == nil && works)
        trailing.stringValue = live.count > 1 ? "+\(live.count - 1)" : ""
        trailing.textColor = ink(.dim)
        showHeld(live)
    }

    /// Whether the list is cut to its icons, which then say what the names do.
    var isAlone: Bool { owner?.cut.isOn == true }
    /// The same on the icon, while it is alone: the mark of the most pressing chat the row stands for.
    private func showHeld(_ chats: [Session]) {
        let top = isAlone ? Self.pressing(chats).first : nil
        var mark = slot.subviews.lazy.compactMap { $0 as? StatusMark }.first
        if mark == nil, top != nil {
            let new = StatusMark(.corner), side = TextSize.of(Metrics.markCorner)
            new.announces = false   // the row's label says it
            slot.addSubview(new)
            NSLayoutConstraint.activate([
                new.trailingAnchor.constraint(equalTo: slot.trailingAnchor, constant: side / 4),
                new.bottomAnchor.constraint(equalTo: slot.bottomAnchor, constant: side / 4)
            ])
            mark = new
        }
        mark?.status = top.map { Self.corner($0) ?? .working }
        if let top { mark?.follow(top) }
    }

    /// A project with nothing in it (no screen with a row, no chat, nothing new) is grey, its logo too, at half, so the
    /// coloured logos left are the projects you're in. The one on screen is in full ink, as the row you're on always
    /// is. A folded project whose chats have only news that isn't a question, a failure or work going on is heavier.
    func showQuiet(folded: Bool) {
        let quiet = isQuiet
        if quiet { paint(ink(.dim)) }
        icon.alphaValue = quiet ? 0.5 : 1
        let held = folded ? node.hidden.compactMap(app.session) : []
        let news =
            held.contains(where: \.isNews)
            && held.allSatisfy { ![.waiting, .error].contains($0.shownStatus) && !$0.worksNow }
        title.font = news ? ink.news : ink.font
    }
    /// The Chats row's bubble (No Project): filled while any chat of the profile the sidebar lists works, in a project
    /// or not, as a symbol that's on is, and outlined otherwise. Going from one to the other crossfades, as a change in
    /// place does.
    func showChatsIcon() {
        let working = Self.anyWorking(app.sessions, app)
        let image = NSImage.symbol(working ? "bubble.left.fill" : "bubble.left")
        if icon.image === NSImage.symbol(working ? "bubble.left" : "bubble.left.fill") { icon.crossfade() }
        icon.image = image
        icon.shadow = nil
    }

    /// Whether a chat that the sidebar lists works: any in Chats, which lists every profile's, and in a project one of
    /// the profile the sidebar lists (every chat with one profile).
    static func anyWorking(_ sessions: [Session], _ app: AppModel) -> Bool {
        let shown = app.arrangement.shownProfile
        return sessions.contains {
            $0.isAgent && $0.shownStatus == .working
                && (NoProject.holds(app.repo(app.worktree($0.worktreeId)?.repoId))
                    || app.arrangement.profileId(of: $0) == shown)
        }
    }

    /// Nothing in the project (`showQuiet`). No Project, the chats outside any project, is no project to be quiet.
    var isQuiet: Bool {
        guard case .project(let id) = node.kind, let repo = app.repo(id), !NoProject.holds(repo) else { return false }
        return !node.holds && !selected
    }

    /// Whether the name is in blue (its chat has answered, and its work still runs), with a glint for the work.
    var glints: Bool { nameInk == SidebarInk.answered }

    /// Sets the name's colour, and the light that crosses it while its chat works (fainter while the chat has said
    /// nothing for minutes) or, answered, still has work running. On the row you're on, a grey name is in full ink, as
    /// the line under it is.
    func paint(_ color: NSColor, shimmer: Bool = false, quiet: Bool = false) {
        nameInk = color
        shimmering = shimmer
        showRaised()
        title.shimmer(shimmer || glints, quiet: quiet, glint: glints)
        showUnderline()
    }

    /// A grey name in full ink on the row you're on, and under the pointer (`raised`); a name in a state's colour keeps
    /// it. A working name is drawn a step brighter than the ink, for its light (`NSTextField.lit`). While the pointer
    /// rests on another chat, a name in plain ink is grey, the row you're on too (`outOfLight`).
    func showRaised() {
        let base = nameInk ?? ink(.full)
        let color = outOfLight && base == ink(.full) && !shimmering ? ink(.dim) : base
        let shown = (selected && !outOfLight || raised) && color == ink(.dim) ? ink(.full) : color
        title.textColor = shimmering ? title.lit(shown) : shown
    }

    /// Whether the keys are in what the row stands for: a chat's page has them in the pages' half, not its chat.
    private var hasKeys: Bool {
        let bench = app.workbench, away = bench.webHasKeys && !bench.inOwnWindow(bench.workspaceId)
        if case .page = node.kind, onScreen, away { return true }
        return selected && !away
    }

    /// Draws the line under the name: solid in the name's colour on the row you're on (faint while the window is
    /// behind another), dotted under a chat on screen beside it, none otherwise. It is as wide as the name.
    func showUnderline() {
        guard !leaving else { return }
        let isPage = if case .page = node.kind { true } else { false }
        let solid = hasKeys
        let dotted = !solid && (selected || onScreen) && (isPage || app.workbench.chatsInSight)
        underline.isHidden = !(solid || dotted) || title.isEditable
        guard !underline.isHidden else { return }
        if underline.superlayer == nil {
            wantsLayer = true
            layer?.addSublayer(underline)
        }
        let key = window?.isKeyWindow ?? true, grey = nameInk == ink(.dim)
        let color =
            solid
            ? (key ? (grey ? ink(.full) : nameInk ?? ink(.full)) : ink(.faint)) : grey ? ink(.faint) : ink(.other)
        let frame = title.convert(title.bounds, to: self)   // the name sits in the row's stack
        let text = min(title.attributedStringValue.size().width, frame.width - 4)
        let y = frame.minY + title.lastBaselineOffsetFromBottom + ink.font.descender - 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: frame.minX + 2, y: y))
        path.addLine(to: CGPoint(x: frame.minX + 2 + max(0, text), y: y))
        CATransaction.still {
            underline.frame = bounds
            underline.path = path
            underline.strokeColor = color.cgColor
            underline.lineWidth = Self.underlineWidth
            underline.lineDashPattern = solid ? nil : [Self.underlineWidth, Self.underlineWidth] as [NSNumber]
            underline.fillColor = nil
        }
    }
    static let underlineWidth = Metrics.underline

    /// The line goes to the row picked: the old one runs out to its right, and the new one draws in from the left once
    /// the old is half gone.
    func moveUnderline(selected now: Bool) {
        guard window != nil, !Motion.reduced else { return showUnderline() }
        if now {
            leaving = false
            underline.removeAnimation(forKey: "run")
            showUnderline()
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = Motion.appear
            draw.beginTime = CACurrentMediaTime() + Motion.drawInAfter
            draw.fillMode = .backwards
            draw.timingFunction = Motion.soft
            underline.add(draw, forKey: "draw")
            return
        }
        guard leaving else { return showUnderline() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {   // Core Animation runs the completion on the main thread
                guard let self, self.leaving else { return }
                self.leaving = false
                self.underline.removeAnimation(forKey: "run")
                self.showUnderline()
            }
        }
        let run = CABasicAnimation(keyPath: "strokeStart")
        run.fromValue = 0
        run.toValue = 1
        run.duration = Motion.runOut
        run.timingFunction = CAMediaTimingFunction(name: .easeIn)
        run.fillMode = .forwards
        run.isRemovedOnCompletion = false
        underline.add(run, forKey: "run")
        CATransaction.commit()
    }
}
