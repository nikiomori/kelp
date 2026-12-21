import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// An agent writes the commit. The agent's logo in the Message field asks it, and the chevron beside the logo picks
/// another agent and a model. The agent runs as a session with no tab, reads the changes and proposes commits with
/// `kelp commit add` (the `commitPlan` recipe); it never stages or commits. One commit that takes every file fills the
/// Message field. Anything else becomes a plan over the button, which the user edits before Kelp makes its commits
/// one by one.
struct AgentCommit {
    let agentId: String, agent: String
    /// What the user had written in the field, which goes to the agent as a note.
    let hint: String
    /// How many files the agent reads, for the words in the field.
    let files: Int
    var session: String?
    var status: AgentStatus?
    var sawWork = false
    /// True once the user asked for the agent's tab (Show), so the session is no longer kept out of sight.
    var shown = false
}

/// The words under the field when the agent proposed nothing. A message the agent wrote needs no words, because it is
/// in the field (⌘Z takes it back, and the logo asks again).
struct AgentNote {
    let agentId: String, text: String
}

extension SourceControlController {
    /// Claude Code's quickest model, used when the user hasn't picked one, because a commit message needs no more.
    static let quickModels: Set<String> = ["haiku"]

    var lastAgent: AgentManifest? {
        let agents = commitAgents
        let id = UserDefaults.standard.string(forKey: "scm.commitAgent")
        return agents.first { $0.id == id } ?? agents.first { $0.id == Session.claudeAgent } ?? agents.first
    }
    private var commitAgents: [AgentManifest] {
        app.catalog.installed.filter { Session.isAgent($0.id) }
    }
    func model(for manifest: AgentManifest) -> String? {
        guard manifest.modelFlag != nil else { return nil }
        if let picked = UserDefaults.standard.string(forKey: "scm.commitModel.\(manifest.id)") {
            return picked.isEmpty ? nil : picked
        }
        return manifest.models.first { Self.quickModels.contains($0) }
    }

    func chooseCommitWriter(_ manifest: AgentManifest, model: String?) {
        UserDefaults.standard.set(manifest.id, forKey: "scm.commitAgent")
        UserDefaults.standard.set(model ?? "", forKey: "scm.commitModel.\(manifest.id)")
        showAgentCommit()
    }

    @objc func askLastAgent() {
        guard let agent = lastAgent else { return agentMenu() }
        ask(agent, model: model(for: agent))
    }

    /// Choosing a writer is a preference; only the logo (or its shortcut) asks it to write.
    @objc func agentMenu() {
        if let shown = agentUI.picker, shown.isShown { return shown.performClose(nil) }
        guard let selected = lastAgent else { return }
        let popover = Popover.make(CommitAgentPicker(source: self, agents: commitAgents, selected: selected))
        agentUI.picker = popover
        let button = agentUI.chevron
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    /// Asks the agent `manifest` to read what a commit would take now (the staged files, else every change) and to
    /// propose its commits.
    func ask(_ manifest: AgentManifest, model: String?) {
        guard let wid = worktreeId, agentCommits[wid] == nil, !busy, !changes.isEmpty else { return NSSound.beep() }
        guard !changes.contains(where: \.conflicted) else {
            return Banner.show(String(localized: "Resolve the merge conflicts before asking for commits."))
        }
        let all = GitCommit.takesEverything(changes)
        let hint = message.string.trimmingCharacters(in: .whitespacesAndNewlines)
        agentCommits[wid] = AgentCommit(
            agentId: manifest.id, agent: manifest.name, hint: hint,
            files: all ? changes.count : changes.count(where: \.staged))
        plans[wid] = nil
        notes[wid] = nil
        showAgentCommit()
        // A remote project's agent runs here, where `kelp` is. It reads the changes on the host over Kelp's own
        // connection to it, so no login is asked.
        let remote = app.worktree(wid).flatMap { RemoteHost.of($0.path) }
        var command = all ? "git status --short; git diff HEAD" : "git diff --cached"
        if let remote {
            command =
                ([remote.ssh] + remote.sshArgs(tty: false) + ["cd \(RemoteHost.cdArg(remote.path)) && \(command)"])
                .map(ShellQuote.word).joined(separator: " ")
        }
        var vars = [
            "scope": all ? "the uncommitted changes, new files included" : "the staged changes",
            "command": command,
            "hint": hint.isEmpty ? "" : "\n\nWhat the user wrote about them: \(hint)"
        ]
        vars["messageInstructions"] = CommitPromptPreference.custom()
        Task {
            guard let prompt = await app.call(RecipeRender(id: wid, name: "commitPlan", vars: vars)),
                let session = await app.call(
                    app.workbench.sized(
                        SessionCreate(
                            cwd: remote == nil ? nil : NSHomeDirectory(), worktreeId: wid, agent: manifest.id,
                            model: model,
                            prompt: prompt,
                            title: String(localized: "Commit: \(manifest.name)"))))
            else {
                agentCommits[wid] = nil
                return showAgentCommit(in: wid)
            }
            guard agentCommits[wid] != nil else {   // the user stopped it while it started
                await app.call(SessionKill(id: session.id))
                return
            }
            agentCommits[wid]?.session = session.id
            app.upsert(session)
            app.workbench.hideTab(uri: TabURI.session(session.id))   // the tab showed before the session's id came back
            showAgentCommit(in: wid)
        }
    }

    /// Follows the agents' statuses as they move, whichever workspace is on screen. An agent that has worked and then
    /// stopped is done.
    func followAgentCommits() {
        track(owner: self) { [weak self, app] in
            let sessions = app.sessions   // read even with no agent asked, because only what was read is observed
            return (self?.agentCommits ?? [:]).compactMapValues { run in
                run.session.map { sid in sessions.first { $0.id == sid }?.status ?? .exited }
            }
        } changed: { [weak self] statuses in
            for (wid, status) in statuses { self?.moved(wid, status) }
        }
    }

    private func moved(_ wid: String, _ status: AgentStatus) {
        guard var run = agentCommits[wid] else { return }
        if status == .working { run.sawWork = true }
        run.status = status
        agentCommits[wid] = run
        switch status {
        case .exited, .error: finishAgent(wid)
        case .done where run.sawWork, .idle where run.sawWork: finishAgent(wid)
        default: showAgentCommit(in: wid)
        }
    }

    @objc func stopAgentCommit() {
        guard let wid = worktreeId, let run = agentCommits.removeValue(forKey: wid) else { return }
        Task {
            if let sid = run.session { await app.call(SessionKill(id: sid)) }
            _ = await app.quiet(CommitPlanTake(worktreeId: wid))   // what it proposed before the stop is dropped too
        }
        showAgentCommit()
    }

    /// The sessions of agents writing commits that are kept out of sight: no tab and no row in the sidebar, until Show.
    var hiddenAgentSessions: Set<String> {
        Set(agentCommits.values.filter { !$0.shown }.compactMap(\.session))
    }

    @objc func showAgentSession() {
        guard let wid = worktreeId, let sid = agentCommits[wid]?.session else { return }
        agentCommits[wid]?.shown = true
        app.workbench.open(TabURI.session(sid), split: .right)
    }

    /// Called when the agent stopped. What it proposed becomes the message or the plan, and its session ends; when it
    /// proposed nothing, its tab opens beside instead, so the user can see
    /// why. Returns the work, for a test to wait on.
    @discardableResult
    func finishAgent(_ wid: String) -> Task<Void, Never>? {
        guard let run = agentCommits.removeValue(forKey: wid) else { return nil }
        return Task {
            // The files are read first and the plan last, because the daemon forgets a plan as it hands it over, so
            // nothing that can fail may come after. A read that failed says so in a banner and never passes for an
            // agent that proposed nothing. The session then stays, and a plan not taken yet comes with the next ask's.
            guard let status = await app.call(GitStatus(id: wid)),
                let proposed = await app.call(CommitPlanTake(worktreeId: wid))
            else { return showAgentCommit(in: wid) }
            let all = GitCommit.takesEverything(status)
            let scope = status.filter { all || ($0.staged && !$0.conflicted) }.map(\.path)
            let plan = CommitPlan(agent: run.agent, proposed: proposed, changed: scope)
            if let sid = run.session {
                if plan.commits.isEmpty {
                    app.workbench.open(TabURI.session(sid), split: .right, focus: false)
                } else {
                    await app.call(SessionKill(id: sid))
                }
            }
            took(plan, from: run, scope: scope, in: wid)
        }
    }

    private func took(_ plan: CommitPlan, from run: AgentCommit, scope: [String], in wid: String) {
        if plan.commits.isEmpty {
            notes[wid] = AgentNote(agentId: run.agentId, text: String(localized: "No commits from \(run.agent)"))
        } else if plan.commits.count == 1, Set(plan.files) == Set(scope), let only = plan.commits.first {
            guard wid == worktreeId else {
                drafts[wid] = only.message
                return
            }
            showAgentCommit()   // put the field back on screen first, because measured while hidden it kept one line
            write(only.message)
            return
        } else {
            plans[wid] = plan
        }
        showAgentCommit(in: wid)
    }

    /// Writes the message into the field as if typed over what was there, so ⌘Z brings the user's words back.
    private func write(_ text: String) {
        let all = NSRange(location: 0, length: (message.string as NSString).length)
        guard message.shouldChangeText(in: all, replacementString: text) else { return }
        message.replaceCharacters(in: all, with: text)
        message.didChangeText()   // the field grows to fit the text (onChange)
        message.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        message.window?.makeFirstResponder(message)
        DispatchQueue.main.async { [weak self] in self?.messageChanged() }   // once the field has its width back
    }

    /// Asks the same agent once more, from what the field says now.
    @objc func askAgainForCommits() {
        guard let wid = worktreeId else { return }
        notes[wid] = nil
        askLastAgent()
    }

    func discardPlan() {
        guard let wid = worktreeId else { return }
        plans[wid] = nil
        showAgentCommit()
    }

    func editPlan(_ change: (inout CommitPlan) -> Void) {
        guard let wid = worktreeId, var plan = plans[wid] else { return }
        change(&plan)
        plans[wid] = plan.commits.isEmpty ? nil : plan
        showAgentCommit()
    }

    /// Makes the plan's commits one by one from the top, each taking only its own files. Every round takes the
    /// plan as it stands, so what the user edits, moves or removes meanwhile counts for the commits not made yet. The
    /// one being made goes in as it was when it started. Discard Plan stops the rest, and nothing is pushed. A failure
    /// stops at that commit (the banner offers the agent's fix), the commits made so far stay, and the rest wait for
    /// the button again.
    func makeCommits(push: Bool) {
        guard let wid = worktreeId, let plan = plans[wid], !busy else { return NSSound.beep() }
        guard plan.commits.allSatisfy(Self.hasMessage) else { return }
        let several = repos != nil
        begin(wid)
        Task { [self] in
            var made: [CommitPlan.Commit] = [], head = "", failed = false, discarded = false
            while !discarded, let commit = plans[wid]?.commits.first {
                guard Self.hasMessage(commit), let hash = await make(commit, in: wid) else {
                    failed = true
                    break
                }
                made.append(commit)
                head = hash
                discarded = plans[wid] == nil
                leaveOut(commit.files, in: wid)
            }
            let pushed = push && !failed && !discarded ? await GitSync.push(app, wid) : false
            end(wid)
            finish(
                pushed ? String(localized: "Pushed") : String(localized: "Committed"),
                ok: !failed && (pushed || discarded || !push), quiet: true, in: wid)
            reloadAll()
            guard !made.isEmpty, !pushed else { return }
            // In a folder of repositories each has commits of its own, which `git.undoCommits` doesn't undo together.
            let undo: @MainActor () -> Void = { [weak self, head, made] in self?.undoCommits(wid, head: head, made) }
            Banner.show(
                String(localized: "\(made.count) commits made"),
                action: several ? nil : (String(localized: "Undo"), undo))
        }
    }

    /// Whether `commit` has a message to go in with; without one, a banner asks for it.
    private static func hasMessage(_ commit: CommitPlan.Commit) -> Bool {
        let written = !commit.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !written { Banner.show(String(localized: "Write a message for each commit first."), style: .error) }
        return written
    }

    /// Makes one commit of the plan. Returns its hash, or nil once git's refusal was offered to the agent.
    private func make(_ commit: CommitPlan.Commit, in wid: String) async -> String? {
        let result = await app.tryCall(
            GitCommitPaths(worktreeId: wid, files: commit.files, message: commit.message))
        if let error = result.error { GitFix(app).offer(error, recipe: "fixCommit", worktree: wid) }
        return result.value
    }

    /// Takes files just committed out of the plan, wherever they were moved meanwhile. A file moved into that commit
    /// too late to go with it keeps the card, and goes in the next commit.
    private func leaveOut(_ files: [String], in wid: String) {
        guard var plan = plans[wid] else { return }
        for file in files { plan.move(file, to: nil) }
        plans[wid] = plan.commits.isEmpty ? nil : plan
        showAgentCommit(in: wid)
    }

    /// Undoes the commits just made: their changes are staged again, and their part of the plan goes back over what's
    /// left.
    private func undoCommits(_ wid: String, head: String, _ done: [CommitPlan.Commit]) {
        Task {
            guard await app.call(GitUndoCommits(worktreeId: wid, head: head, count: done.count)) != nil else { return }
            var plan = plans[wid] ?? CommitPlan(agent: lastAgent?.name ?? "", proposed: [], changed: [])
            plan.commits = done + plan.commits
            plans[wid] = plan
            showAgentCommit(in: wid)
            reloadAll()
        }
    }

    /// The items a file row's menu gets while there's a plan: which commit the file goes into, another commit, a new
    /// one, or none.
    func planItems(_ menu: NSMenu, _ file: String, _ plan: CommitPlan) {
        menu.addItem(.separator())
        let now = plan.number(of: file)
        for index in plan.commits.indices {
            let title =
                now == index + 1
                ? String(localized: "In Commit \(index + 1)") : String(localized: "Move to Commit \(index + 1)")
            menu.add(title) { [weak self] in self?.editPlan { $0.move(file, to: index) } }.state =
                now == index + 1 ? .on : .off
        }
        menu.add(String(localized: "Move to a New Commit")) { [weak self] in
            self?.editPlan { $0.move(file, to: $0.commits.count) }
        }
        if now != nil {
            menu.add(String(localized: "Leave Out of the Commits")) { [weak self] in
                self?.editPlan { $0.move(file, to: nil) }
            }
        }
    }

    func showAgentCommit(in wid: String) {
        if wid == worktreeId { showAgentCommit() }
    }
}
