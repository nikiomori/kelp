import AppKit
import Core
import DesignKit
import WorkbenchKit

/// Making a new chat, group or branch: where it goes (the project asked for, or else the one shown), and starting its
/// agent.
@MainActor
extension Workbench {
    /// A new isolated workspace in the project on screen (or the first project). ⌘N and New Chat on a project's row
    /// start a new agent on the screen you are on, or on that project's own screen when you are in another project.
    /// With nothing on screen, it is a chat with no project. `cwd` starts it in that folder (New Chat in Folder…), and
    /// `prompt` is its first task.
    package func newChat(repo: String? = nil, cwd: String? = nil, prompt: String? = nil) {
        Task {
            // Right after launch the project list may not have arrived yet, and ⌘N must not turn into "Add Project".
            let model = app
            await model.waitForConnection()
            let here = model.worktree(workspaceId)
            guard
                let rid = repo ?? here?.repoId ?? model.repos.first(where: NoProject.holds)?.id ?? model.repos.first?.id
            else {
                addProject()
                return
            }
            guard
                let screen = model.repo(rid).flatMap({
                    newChatScreen(in: $0, current: here, rows: model.openWorkspaces)
                })
            else {
                return
            }
            await startChat(
                on: screen.id, cwd: cwd, app.catalog.startable.map { StartOrder(agent: $0, prompt: prompt) })
        }
    }

    /// ⌘N. At a web page it asks for the task first, on the line that finds pages and chats too, where Return alone
    /// starts the chat as ever. With the keys in the chats, or with nothing to start, it doesn't ask.
    @_spi(Window) public func askNewChat() {
        guard placeInFront, !app.repos.isEmpty, app.catalog.startable != nil, let place else { return newChat() }
        place.newChat()
    }

    /// ⇧⌘N makes a group: a screen of its own under a heading, with nothing on it yet. Its empty screen offers an
    /// agent, a terminal or a file, as "+" does. The group lives while it's on screen (`WorkspaceActions.left`), and
    /// its first prompt names it.
    @_spi(Window) public func newGroup(repo: String? = nil) {
        Task {
            guard let rid = await project(repo) else { return }
            if let id = await app.call(WorkspaceCreate(repoId: rid))?.id { show(workspace: id) }
        }
    }

    /// New Chat in New Group, and a click on an agent with ⌘ held (`EditorArea.startAgent`): the group ⇧⌘N makes with
    /// the agent already started in it, one step where there were two.
    @_spi(Window) public func newChatInGroup(repo: String? = nil, agent: String? = nil) {
        Task { await newChatInGroup(repo: repo, (agent ?? app.catalog.startable).map { StartOrder(agent: $0) }) }
    }
    /// The same with what the empty workspace's page asks for. Returns whether its agent started.
    @discardableResult func newChatInGroup(repo: String?, _ order: StartOrder?) async -> Bool {
        guard let rid = await project(repo), let id = await app.call(WorkspaceCreate(repoId: rid))?.id
        else { return false }
        return await startChat(on: id, order)
    }

    /// ⌃⌘N, and Own Branch on a group's empty screen, make the same with code of its own: a new branch from the
    /// project's base, in its own folder. The first prompt names both. A .kelp.yaml not yet trusted asks once the
    /// screen is there, so its setup waits for nobody.
    @_spi(Window) public func newBranch(repo: String? = nil) {
        Task {
            guard let rid = await project(repo), let made = await app.call(WorktreeCreate(repoId: rid)) else { return }
            let id = made.worktree.id
            show(workspace: id)
            if made.setupNeedsTrust == true { await KelpFile(app: app).setup(id, pullRequest: nil) }
        }
    }

    /// ⌥⌃⌘N, "New Group on Branch…", shows the sheet (`NewChatSheet`) that picks a new branch by name, an existing
    /// branch, or a pull request, and the agent to start on it.
    @_spi(Window) public func newBranchAsking(repo: String? = nil) {
        Task {
            guard let rid = await project(repo) else { return }
            let worktree = app.openWorkspaces.first { $0.repoId == rid }, base = app.repo(rid)?.baseBranch ?? "main"
            var branches: BranchInfo?
            if let worktree { branches = await app.quiet(GitBranches(id: worktree.id)) }
            // The open PRs come from the project's watch, or else are read once. With none (gh missing, or not read
            // yet), a branch or a name still works.
            let prs: [GitHub.PullRequest]
            do { prs = try await PRsEvent.open(rid, in: app) } catch { prs = [] }
            let agents = app.catalog.installed.filter { $0.id != Session.shellAgent }.map {
                (id: $0.id, name: $0.name)
            }
            let sheet = NewChatSheet(
                local: branches?.local ?? [base], remote: branches?.remote ?? [], base: base, prs: prs,
                agents: agents,
                picked: app.catalog.defaultAgent)
            let alert = NSAlert()
            alert.messageText = String(localized: "New Chat on Branch")
            alert.accessoryView = sheet.view
            alert.addButton(withTitle: String(localized: "Start"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.window.initialFirstResponder = sheet.name
            guard await runSheet(alert) == .alertFirstButtonReturn else { return }
            let choice = sheet.choice
            guard let made = await app.call(NewChatSheet.request(choice, repo: rid)) else { return }
            await startChat(
                on: made.worktree.id, (choice.agent ?? app.catalog.startable).map { StartOrder(agent: $0) })
            if made.setupNeedsTrust == true { await KelpFile(app: app).setup(made.worktree.id, pullRequest: choice.pr) }
        }
    }

    /// The project a new screen goes to: the one asked for, the one on screen, or the first. With no project, this
    /// starts adding one.
    private func project(_ repo: String?) async -> String? {
        let model = app
        await model.waitForConnection()
        guard let id = repo ?? model.worktree(workspaceId)?.repoId ?? model.repos.first?.id else {
            addProject()
            return nil
        }
        return id
    }

    /// Starts a new agent of the default kind before anything shows, so it comes as a row of its own. With no agent on
    /// this Mac, the empty screen offers to install one.
    /// Starts what is asked on a screen and shows it there, or the screen alone when no agent started.
    @discardableResult private func startChat(on id: String, cwd: String? = nil, _ order: StartOrder?) async -> Bool {
        var chat: Session?
        if let order {
            var create = sized(order.create(in: id))
            create.cwd = cwd
            create.kelpProfile = app.arrangement.chatProfile(in: id)   // outside every project: the sidebar's profile
            chat = await app.call(create)
        }
        guard let chat else {
            show(workspace: id)
            return false
        }
        app.upsert(chat)
        order?.give(to: chat, app)
        focus(session: chat.id)
        return true
    }
}
