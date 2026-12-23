// What the sync popover shows: the branch's standing, its primary action, the commits and changes, CI.
import AppKit
import Core
import DesignKit
import KelpKit

extension SyncPopover {
    // MARK: state

    func update() {
        let was = view.window == nil ? nil : root.fittingSize
        let info = app.latest(GitEvent.self, folder)?.shownBranches, running = GitSync.state(app).running[wid]?.title
        let ahead = info?.ahead ?? 0, behind = info?.behind ?? 0, published = info?.upstream != nil
        let hasRemote = published || !(info?.remote.isEmpty ?? true), unpublished = info?.unpublished
        name.attributedTitle = NSAttributedString(
            string: info?.current ?? info?.head ?? "HEAD",
            attributes: [.font: NSFont.ui(TextSize.body, weight: .semibold), .foregroundColor: NSColor.labelColor])
        name.image = .symbol("chevron.down", String(localized: "Switch Branch"))
        name.isEnabled = info != nil && running == nil
        state.stringValue = Self.standing(
            upstream: info?.upstream, ahead: ahead, behind: behind, hasRemote: hasRemote, unpublished: unpublished)
        fetched.attributedStringValue = line(unsynced?.fetched.map { Self.fetched(Date(timeIntervalSince1970: $0)) })

        fetch.isHidden = !hasRemote
        fetch.isEnabled = running == nil
        publishes = unpublished != nil
        showPrimary(
            ahead: ahead, behind: behind, published: published,
            possible: (hasRemote || publishes) && info?.current != nil, running: running)
        showStatus(running)
        loadLists(info)
        showLists(ahead: ahead, behind: behind, published: published)
        showCI()
        showChanges()
        // Once it's on screen, what comes or goes (the commits read after it opened, CI) dissolves in place, rather
        // than in one frame.
        if let was, root.fittingSize != was { root.crossfade() }
        fit()
    }

    /// Sizes the popover from its words and its edges around them (the shadow margin and the arrow), known once it's
    /// shown.
    private func fit() {
        let size = root.fittingSize, edges = view.safeAreaInsets
        let wanted = NSSize(
            width: size.width + edges.left + edges.right, height: size.height + edges.top + edges.bottom)
        if preferredContentSize != wanted { preferredContentSize = wanted }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        fit()
    }

    /// Where the branch stands, in one line.
    static func standing(upstream: String?, ahead: Int, behind: Int, hasRemote: Bool, unpublished: Int?) -> String {
        if let unpublished {
            return unpublished == 1
                ? String(localized: "Not on GitHub yet · 1 commit")
                : String(localized: "Not on GitHub yet · \(unpublished) commits")
        }
        guard let upstream else {
            return hasRemote
                ? String(localized: "Not on a remote yet") : String(localized: "No remote — add one in Source Control")
        }
        switch (ahead, behind) {
        case (0, 0): return String(localized: "Up to date with \(upstream)")
        case (_, 0):
            return ahead == 1
                ? String(localized: "1 commit ahead of \(upstream)")
                : String(localized: "\(ahead) commits ahead of \(upstream)")
        case (0, _):
            return behind == 1
                ? String(localized: "1 commit behind \(upstream)")
                : String(localized: "\(behind) commits behind \(upstream)")
        // What is to pull comes first, as in the title bar's chip (↓3 ↑37) and on the button under this line.
        default: return String(localized: "\(behind) behind, \(ahead) ahead of \(upstream)")
        }
    }

    /// The grey line under the standing: when it was fetched, and why the background fetch fails, if it does
    /// ("offline"), in the text's colour: the counts above may be old.
    private func line(_ fetched: String?) -> NSAttributedString {
        let quiet: [NSAttributedString.Key: Any] = [
            .font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.secondaryLabelColor
        ]
        let line = NSMutableAttributedString(string: fetched ?? "", attributes: quiet)
        if let trouble = BackgroundFetch.of(app).trouble(wid) {
            if fetched != nil { line.append(NSAttributedString(string: " · ", attributes: quiet)) }
            var loud = quiet
            loud[.foregroundColor] = NSColor.labelColor
            line.append(NSAttributedString(string: BackgroundFetch.words(trouble, inPopover: true), attributes: loud))
        }
        return line
    }

    /// "fetched 4m ago", which says how old the counts may be.
    static func fetched(_ date: Date) -> String {
        let ago = shortAgo(date)
        let words =
            ago == String(localized: "now")
            ? String(localized: "fetched just now") : String(localized: "fetched \(ago) ago")
        return words.replacingOccurrences(of: " ", with: "\u{00A0}")   // one piece, should the line go on to a second
    }

    /// The one sync that matters now, sized to its word; none when there's nothing to move. A rejected push turns it
    /// into the fix.
    private func showPrimary(ahead: Int, behind: Int, published: Bool, possible: Bool, running: String?) {
        let (title, ops) =
            publishes
            ? (String(localized: "Publish to GitHub"), [])
            : Self.action(ahead: ahead, behind: behind, published: published, rejected: result?.rejected == true)
        primaryOps = ops
        primary.isHidden = !possible || (ops.isEmpty && !publishes)
        action.isHidden = primary.isHidden
        let text = running ?? title
        primary.title = text
        primary.font = .ui(TextSize.body)   // a push button's own weight, as Commit in the panel
        primary.isEnabled = running == nil
    }

    /// The button's word. The line at the top already counts the commits, so the button only says what it does.
    static func action(ahead: Int, behind: Int, published: Bool, rejected: Bool) -> (String, [GitRemoteOp.Step]) {
        if !published { return (String(localized: "Publish Branch"), [.push]) }
        if rejected || (ahead > 0 && behind > 0) { return (String(localized: "Pull, then push"), [.pull, .push]) }
        if behind > 0 { return (String(localized: "Pull"), [.pull]) }
        if ahead > 0 { return (String(localized: "Push"), [.push]) }
        return ("", [])
    }

    private func showStatus(_ running: String?) {
        let inButton = running != nil && !primary.isHidden
        busy.isHidden = running == nil || inButton
        if let running {
            busy.startAnimation(nil)
            note.stringValue = inButton ? "" : running
            note.textColor = .secondaryLabelColor
        } else {
            busy.stopAnimation(nil)
            note.stringValue = result?.text ?? ""
            note.textColor = result?.failed == true ? .textRed : .secondaryLabelColor   // no green for done
        }
        note.isHidden = note.stringValue.isEmpty
        status.isHidden = note.isHidden
    }

    /// The commits behind the counts, read again when the head, the upstream or a count moves (a fetch, a commit, a
    /// push).
    private func loadLists(_ info: BranchInfo?) {
        guard let branch = info else { return }
        let key = "\(branch.head ?? "")|\(branch.upstream ?? "")|\(branch.ahead ?? -1)|\(branch.behind ?? -1)"
        guard key != listKey else { return }
        listKey = key
        Task {
            let (lists, error) = await app.tryCall(GitUnsynced(id: wid, limit: Self.shown))
            guard key == listKey else { return }
            if let lists { unsynced = lists }   // a failed read keeps what was read before, under the bar
            failure.show(lists == nil ? error : nil)
            update()
        }
    }

    /// The commits a sync would move, listed under the line that counts them. Only when there are two lists (to pull
    /// and to push) does each get a caption, to tell them apart.
    private func showLists(ahead: Int, behind: Int, published: Bool) {
        let out = unsynced?.outgoing ?? [], inc = unsynced?.incoming ?? []
        // Until the commits are read (or if the read fails) there is no "and N more": nothing above it to be more than.
        let read = unsynced != nil, named = ahead > 0 && behind > 0
        let mine = cut(out, of: ahead), theirs = cut(inc, of: behind)
        outgoing.setViews(
            (named ? [caption(String(localized: "To push"))] : []) + mine.map { row($0, trailing: when($0)) }
                + (read ? more(ahead - mine.count) : []), in: .top)
        outgoing.isHidden = ahead == 0 || outgoing.arrangedSubviews.isEmpty
        incoming.setViews(
            (named ? [caption(String(localized: "To pull"))] : []) + theirs.map { row($0, trailing: when($0)) }
                + (read ? more(behind - theirs.count) : []), in: .top)
        incoming.isHidden = behind == 0 || incoming.arrangedSubviews.isEmpty
        for list in [outgoing, incoming] where named {
            if let head = list.arrangedSubviews.first { list.setCustomSpacing(4, after: head) }
        }
    }

    /// The newest run of each workflow (CI and deploys apart), marked as CI Runs marks them: the first on the grey line
    /// beside "fetched", the others under it, because they are the remote's state. A run opens CI Runs, which has the
    /// logs and Re-run. Settings › Appearance › CI can leave them out.
    private func showCI() {
        let runs =
            !app.settings[SettingKeys.ciPopover]
            ? [] : CIRuns.latest(app.latest(CIEvent.self, folder)?.result?.runs ?? [])
        let shown = runs.prefix(3).map(ciRow)
        let dot = label(fetched.stringValue.isEmpty ? "" : " · ")
        meta.setViews([fetched] + (shown.first.map { [dot, $0] } ?? []), in: .leading)
        // Never fetched and no runs: the line goes, and what's under the standing keeps a part's distance.
        meta.isHidden = fetched.stringValue.isEmpty && shown.isEmpty
        root.setCustomSpacing(meta.isHidden ? Metrics.inset : Metrics.lineGap, after: state)
        ci.setViews(shown.dropFirst() + more(runs.count - shown.count), in: .top)
        ci.isHidden = ci.arrangedSubviews.isEmpty
    }

    /// "◌ CI Running · 3m ›" in grey. A failed run's words are red and bold; its time stays grey.
    private func ciRow(_ run: CIRuns.Run) -> NSView {
        let words = label(""), failed = CIRuns.failed(run.status, run.conclusion)
        let said = NSMutableAttributedString(
            string: run.workflow + " " + CIRunLook.words(run.status, run.conclusion),
            attributes: [
                .font: NSFont.ui(TextSize.row, weight: failed ? .semibold : .regular),
                .foregroundColor: failed ? NSColor.textRed : .secondaryLabelColor
            ])
        said.append(
            NSAttributedString(
                string: " · " + CIRunLook.ago(run.began),
                attributes: [.font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.secondaryLabelColor]))
        words.attributedStringValue = said
        words.lineBreakMode = .byTruncatingTail
        words.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        let line = LinkRow(
            [CIRunLook.mark(run.status, run.conclusion), words],
            said: "\(run.workflow): \(CIRunLook.words(run.status, run.conclusion))"
        ) { [weak self] in
            guard let self else { return }
            RowMarks.of(app).openCI(folder)
            popover?.performClose(nil)
        }
        line.toolTip = [run.title, String(localized: "Click to open CI Runs"), CIRunLook.clickTip(run.url)]
            .joined(separator: "\n")
        return line
    }

    private func caption(_ text: String) -> NSView {
        let field = NSTextField(labelWithString: "")
        field.attributedStringValue = NSAttributedString(string: text, attributes: Self.captionAttributes)
        return field
    }

    /// "11m", as the sidebar and the graph write how long ago. The relative formatter's short style wrote "−11 мин"
    /// in Russian.
    private func when(_ commit: Unsynced.Commit) -> String { shortAgo(Date(timeIntervalSince1970: commit.date)) }

    /// All the commits when they fit in `shown` rows; past that, one row fewer, so "and N more" counts at least two.
    private func cut(_ commits: [Unsynced.Commit], of count: Int) -> [Unsynced.Commit] {
        Array(commits.prefix(count > Self.shown ? Self.shown - 1 : Self.shown))
    }

    private func more(_ count: Int) -> [NSView] {
        guard count > 0 else { return [] }
        let line = label(String(localized: "and \(count) more"))
        line.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        return [line]
    }

    private func row(_ commit: Unsynced.Commit, trailing: String) -> NSView {
        let line = CommitRow(subject: commit.subject, hash: commit.hash, trailing: trailing)
        line.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        return line
    }

    /// The first few changed files, as Source Control lists them: the letter, the folder in grey, and the name.
    private func showFiles(_ list: [FileChange]) {
        let shown = list.prefix(list.count > 3 ? 2 : 3).map { file -> NSView in
            let code = file.letter(inWorktree: file.unstaged || file.untracked)
            let letter = GitLetter(code)   // as Source Control and Files draw it
            let name = NSTextField(labelWithString: "")
            let folder = (file.path as NSString).deletingLastPathComponent
            let text = NSMutableAttributedString(
                string: folder.isEmpty ? "" : folder + "/",
                attributes: [.font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.secondaryLabelColor])
            text.append(
                NSAttributedString(
                    string: (file.path as NSString).lastPathComponent,
                    attributes: [.font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.labelColor]))
            name.attributedStringValue = text
            name.lineBreakMode = .byTruncatingHead
            name.setContentCompressionResistancePriority(.init(250), for: .horizontal)
            name.toolTip = file.path
            let line = NSStackView(views: [letter, name])
            line.spacing = 6
            line.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
            return line
        }
        files.setViews(shown + more(list.count - shown.count), in: .top)
        files.isHidden = list.isEmpty
    }

    func showChanges() {
        let git = app.latest(GitEvent.self, folder), list = git?.changes ?? [], changed = list.count
        let hasRemote = git?.branches.map { $0.upstream != nil || !$0.remote.isEmpty } ?? false
        changes.stringValue =
            changed == 1 ? String(localized: "1 change") : String(localized: "\(changed) changes")
        changes.superview?.isHidden = changed == 0
        stats.attributedStringValue = (changed > 0 ? GitFolders.changes(git?.stats) : nil) ?? NSAttributedString()
        showFiles(list)
        field.isHidden = changed == 0
        nothing.isHidden = changed > 0
        let typed = !message.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        hint.isHidden = changed == 0 || !hasRemote || !typed
        root.setCustomSpacing(hint.isHidden ? 12 : 6, after: field)
        let blocked = list.contains(where: \.conflicted) || GitSync.state(app).running[wid] != nil || committing
        commit.isEnabled = typed && !blocked
        commit.isBordered = commit.isEnabled
        // Its word alone ends where the column does, as "+2 −1" over it and the chevron under it: centred in the room
        // the button keeps, it ended 12 pt short.
        commit.alignment = commit.isEnabled ? .center : .right
        message.isEnabled = !committing
    }
}
