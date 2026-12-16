import AppKit
import Core
import DesignKit
import KelpKit

/// The tab's bar: where it goes, the one thing to do next as the accent's plate (or, while agents are on the PR, the
/// chat that needs you most), Merge on an open PR, Files, and the rest under ⋯. Every button is a glyph and its words
/// on the bar's plate, 22 pt tall, so they line up.
extension ForgeItemTab {
    func prBar() -> NSView {
        guard let view = prView else { return Bar.content([], [moreButton(issueMenu: false)]) }
        let pr = view.pr, work = PRWork(app: app, repoId: repoId, pr: pr)
        let route = Self.route("\(pr.headRefName) → \(view.baseRefName)")
        var trailing: [NSView] = []
        let next = PRWork.next(pr, mine: pr.author == viewer)
        // While an agent is on the PR, its next step would only go to that chat: the chat takes the step's place.
        if let chat = chatButton(PRChats.on(work.worktree, app)) {
            trailing.append(chat)
        } else {
            switch next {
            case .fix:
                trailing.append(
                    Self.main(
                        TextButton(String(localized: "Fix with Agent"), symbol: "wrench.adjustable") {
                            work.fixChecks()
                        }))
            case .answer:
                trailing.append(
                    Self.main(
                        TextButton(String(localized: "Send Review Comments to Agent"), symbol: "text.bubble") {
                            work.answerReviews()
                        }))
            case .review:
                trailing.append(
                    Self.main(
                        TextButton(String(localized: "Review with Agent"), symbol: "eye") {
                            work.review(base: view.baseRefName)
                        }))
            case .merge, .wait: break
            }
        }
        if pr.state == "OPEN" { trailing.append(mergeButton(work, main: next == .merge)) }
        let files = TextButton(String(localized: "Files"), symbol: "doc.plusminus") { work.showFiles() }
        files.toolTip = String(localized: "Its changes against \(view.baseRefName), in its own folder")
        trailing += [files, moreButton(issueMenu: false)]
        return Bar.content([route], trailing, stretching: route)
    }

    /// Merge, a pull-down of GitHub's three ways. While GitHub won't merge the PR it stays, dimmed, its tooltip saying
    /// why, so the bar doesn't change shape as checks finish. It is the main button when nothing else comes first.
    private func mergeButton(_ work: PRWork, main: Bool) -> TextButton {
        let held = PRWork.mergeHeld(work.pr)
        weak var button: TextButton?   // the menu opens under it
        let merge = TextButton(String(localized: "Merge"), symbol: "arrow.triangle.merge") { [weak self] in
            button?.popUpMenuBelow(work.mergeMenu { self?.reload() })
        }
        button = merge
        merge.pullsDown = true
        merge.isMain = main && held == nil
        merge.isEnabled = held == nil
        merge.toolTip = held
        return merge
    }

    /// The chat that needs you most, as the sidebar draws it (`PRChats.view`), on the bar's plate. A click goes to it.
    private func chatButton(_ chats: [Session]) -> TextButton? {
        guard let id = chats.first?.id, let words = PRChats.view(chats, app, size: TextSize.row) else { return nil }
        let app = self.app
        let button = TextButton("") { app.workbench.focus(session: id) }
        // Its size is the words', not an empty title's: it hugs them loosely, and the route on the left (which takes
        // the bar's spare room) gives way before the chat's name does.
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for label in words.subviews where label is NSTextField {
            label.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal)
        }
        button.toolTip = String(localized: "Go to Chat")
        button.setAccessibilityLabel(words.accessibilityLabel())
        button.setAccessibilityHelp(button.toolTip)
        words.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(words)
        NSLayoutConstraint.activate([
            words.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: Metrics.gap),
            words.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -Metrics.gap),
            words.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        return button
    }

    /// The bar's left end: the branch's glyph and its route, in grey, cut in the middle when the bar is narrow.
    private static func route(_ text: String) -> NSView {
        let label = NSTextField.label(
            text, font: .ui(TextSize.row), color: .secondaryLabelColor, truncation: .byTruncatingMiddle)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let glyph = NSImageView(image: .symbol("arrow.triangle.branch", size: Metrics.iconSmall))
        glyph.contentTintColor = .secondaryLabelColor
        let stack = NSStackView(views: [glyph, label])
        stack.spacing = Metrics.gap
        return stack
    }

    private static func main(_ button: TextButton) -> TextButton {
        button.isMain = true
        return button
    }

    func issueBar() -> NSView {
        guard let view = issueView else { return Bar.content([], [moreButton(issueMenu: true)]) }
        let issue = view.issue
        let route = NSTextField.label(
            issue.assignees.isEmpty
                ? String(localized: "Nobody assigned")
                : String(localized: "Assigned to \(issue.assignees.joined(separator: ", "))"),
            font: .ui(TextSize.row), color: .secondaryLabelColor)
        var trailing: [NSView] = []
        if let folder = issueFolder {
            trailing.append(
                Self.main(
                    TextButton(String(localized: "Open Its Group"), symbol: "rectangle.stack") { [app] in
                        app.workbench.show(workspace: folder.id)
                    }))
        } else if issue.state == "OPEN" {
            trailing.append(
                Self.main(
                    TextButton(String(localized: "Start on Own Branch"), symbol: "arrow.triangle.branch") {
                        [weak self] in self?.startOnBranch()
                    }))
        }
        // Beside Start: the issue as a task, or the task it is already.
        let rows = TaskViews.rows([(repoId, app.latest(TasksEvent.self, repoId)?.pages ?? [])], session: app.session)
        let add = TasksViewController.taskAction(
            app, known: rows.first { $0.task.issue == issue.url }, repo: repoId, title: issue.title, url: issue.url)
        trailing.insert(TextButton(add.title, symbol: "checklist") { add.action() }, at: 0)
        trailing.append(moreButton(issueMenu: true))
        return Bar.content([route], trailing, stretching: route)
    }

    private func moreButton(issueMenu: Bool) -> NSView {
        let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) {}
        more.restFill = .fillRest   // on the plate the buttons beside it stand on
        more.onClick = { [weak self, weak more] in
            guard let self, let more else { return }
            let menu = issueMenu ? self.issueMoreMenu() : self.prMoreMenu()
            more.popUpMenuBelow(menu)
        }
        return more
    }

    private func prMoreMenu() -> NSMenu {
        let menu = NSMenu()
        if let view = prView {
            let pr = view.pr, work = PRWork(app: app, repoId: repoId, pr: pr)
            menu.add(
                work.worktree == nil
                    ? String(localized: "Open in Its Own Folder") : String(localized: "Open Its Folder")
            ) {
                work.openFolder()
            }
            PRChats.addGoTo(menu, PRChats.on(work.worktree, app), app)
            menu.add(String(localized: "Review with Agent")) { work.review(base: view.baseRefName) }
            if pr.checks.failed > 0 { menu.add(String(localized: "Fix Checks with Agent")) { work.fixChecks() } }
            menu.add(String(localized: "Send Review Comments to Agent")) { work.answerReviews() }
            if pr.state == "OPEN" {
                menu.add(String(localized: "Merge"), submenu: work.mergeMenu { [weak self] in self?.reload() })
            }
            menu.addItem(.separator())
        }
        addCommon(menu)
        return menu
    }

    private func issueMoreMenu() -> NSMenu {
        let menu = NSMenu()
        if let issue = issueView?.issue, issue.state == "OPEN" {
            menu.add(String(localized: "Start on Own Branch")) { [weak self] in self?.startOnBranch() }
            menu.add(String(localized: "Start Here")) { [weak self] in self?.startHere() }
            menu.addItem(.separator())
        }
        addCommon(menu)
        return menu
    }

    private func addCommon(_ menu: NSMenu) {
        if let url = webURL {
            menu.add(String(localized: "Open in Browser")) { Forge.open(url) }
            menu.add(String(localized: "Copy Link")) { copyText(url) }
        }
        menu.add(String(localized: "Refresh")) { [weak self] in self?.reload() }   // the word every panel uses
    }

    /// Has an agent review the pull request in this tab against its base, as the bar's and ⋯'s Review with Agent.
    func reviewWithAgent() {
        guard let view = prView else { return }
        PRWork(app: app, repoId: repoId, pr: view.pr).review(base: view.baseRefName)
    }

    /// Starts a group on a branch of its own named after the issue, and gives its agent the issue to read before
    /// sending. The PR from that branch says it fixes the issue.
    func startOnBranch() {
        guard let issue = issueView?.issue else { return }
        IssueWork(app: app, repoId: repoId).startOnBranch(issue)
    }

    /// Starts the default agent in the group on screen, on whatever branch it has out.
    func startHere() {
        guard let issue = issueView?.issue else { return }
        IssueWork(app: app, repoId: repoId).startHere(issue)
    }
}

/// Starting work from an issue: on a branch of its own (`task.fromIssue`), or in the group on screen.
@MainActor
struct IssueWork {
    let app: AppModel, repoId: String

    func startOnBranch(_ issue: GitHub.Issue) {
        Task {
            guard
                let made = await app.call(
                    TaskFromIssue(
                        repoId: repoId, ref: "#\(issue.number)", title: issue.title, body: issue.body, url: issue.url,
                        agent: app.catalog.defaultAgent))
            else { return }
            app.upsert(made.session)
            app.workbench.focus(session: made.session.id)
            TasksViewController.noteStarted(
                app, repo: repoId, title: issue.title, url: issue.url, chat: made.session.id)
            if made.setupNeedsTrust { await KelpFile(app: app).setup(made.worktree.id, pullRequest: nil) }
        }
    }

    /// Types the issue's text in without sending it, because whoever filed the issue wrote it, so the user reads it
    /// before the agent acts.
    func startHere(_ issue: GitHub.Issue) {
        Self.startHere(app, ["ref": "#\(issue.number)", "title": issue.title, "body": issue.body, "url": issue.url])
    }

    /// The default agent starts in the workspace on screen with the project's `issue` recipe typed in (as `kelp github
    /// issue` writes it: the title and body framed as someone else's words), a GitHub issue's or a tracker's task's.
    static func startHere(_ app: AppModel, _ vars: [String: String]) {
        guard let starter = app.workbench.starter, let wid = app.workbench.workspaceId else {
            NSSound.beep()
            return
        }
        Task {
            guard let brief = await app.call(RecipeRender(id: wid, name: "issue", vars: vars)) else { return }
            let repo = app.worktree(wid)?.repoId
            starter.newAgent(nil, prompt: brief, draft: true) { session in
                // The chat is the issue's task's: a line with the issue's link, written down if there is none.
                guard let repo, let title = vars["title"], let url = vars["url"] else { return }
                TasksViewController.noteStarted(app, repo: repo, title: title, url: url, chat: session.id)
            }
        }
    }
}
