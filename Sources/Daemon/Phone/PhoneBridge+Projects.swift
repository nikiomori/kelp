import AgentData
import Agents
import Core
import CoreUsage
import Foundation

// This file holds what a phone sees beside the agents, and what it may start. That is the Mac's projects in the
// sidebar's order, their icons, the agents that run on this Mac, and an agent's conversation. A phone could already
// tell a running agent anything. Starting an agent is kept to the projects and agents listed here, and it is called
// as the user's own call, like Allow.

extension PhoneBridge {
    /// An agent that a phone may start, because its program is on this Mac.
    struct Kind: Equatable, Sendable {
        var id: String, name: String
        /// Whether new chats start with this agent (`agents.default`). The page's sheet opens with it chosen.
        var isDefault = false
    }

    /// Runs work that reads a disk or asks the login shell off the bridge's own thread. Returns nil once the daemon
    /// stops taking work.
    func offloaded<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value? {
        do { return try await offloads.run(work) } catch { return nil }
    }

    /// Returns the projects as the sidebar lists them, by name unless the user dragged them into another order
    /// (`sidebar.order`). It leaves out the chats that have no project, because each of those gets a folder of its
    /// own, made in Kelp's window.
    func projects() -> [Repo] {
        let repos = Log.session.attempt("reading the projects") { try store.repos() } ?? []
        let scratch = Paths.real(root.appendingPathComponent("scratch").path)
        return inSidebarOrder(repos.filter { scratch == nil || Paths.real($0.path) != scratch })
    }

    /// Returns a project's first workspace that is not archived, in the sidebar's order. An agent started from the
    /// phone begins there.
    func firstWorkspace(of repo: Repo) -> Worktree? {
        let all = Log.session.attempt("reading the workspaces") { try store.worktrees(repo: repo.id) } ?? []
        return inSidebarOrder(all.filter { !$0.archived }).first
    }

    private func inSidebarOrder<Row: Identifiable>(_ rows: [Row]) -> [Row] where Row.ID == String {
        let kept = Log.session.attempt("reading the sidebar's order") {
            try store.uiState(prefix: StateKeys.sidebarOrder)
        }
        let order = kept?[StateKeys.sidebarOrder]?.array?.compactMap(\.string) ?? []
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return rows.enumerated().sorted { (rank[$0.1.id] ?? .max, $0.0) < (rank[$1.1.id] ?? .max, $1.0) }.map(\.1)
    }

    /// Returns the agents a phone may start. The list is empty while Settings › Phone keeps starting agents off, so
    /// the page offers no "+" and a start is refused.
    /// Limit: an agent counts when its command is on the login shell's PATH, with no check that it runs, so a shim
    /// whose program is gone counts.
    func kinds() async -> [Kind] {
        guard settings[SettingKeys.phoneStartAgents] else { return [] }
        let agents = Paths.agents(in: root), usual = settings[SettingKeys.defaultAgent]
        let found = await offloaded {
            AgentManifest.load(dir: agents).filter { Session.isAgent($0.id) && LoginPath.find($0.command) != nil }
                .map { Kind(id: $0.id, name: $0.name, isDefault: $0.id == usual) }
        }
        return found ?? []
    }

    /// Returns the `projects` and `kinds` fields of the agents list.
    func projectsAndKinds() async -> [String: JSONValue] {
        let projects = projects(), kinds = await kinds()
        await findIcons(projects)
        let colors = ProjectColor.read(
            Log.session.attempt("reading project colors") {
                try store.uiState(prefix: ProjectColor.key)[ProjectColor.key]
            } ?? nil)
        return [
            "projects": .array(
                projects.map { project in
                    var fields: [String: JSONValue] = [
                        "id": .string(project.id), "name": .string(project.name),
                        "icon": .bool(iconFiles[project.path]?.file != nil)
                    ]
                    if let ink = colors[project.id]?.ink {
                        fields["color"] = .object([
                            "light": .string(String(format: "#%06x", ink.light)),
                            "dark": .string(String(format: "#%06x", ink.dark))
                        ])
                    }
                    return .object(fields)
                }),
            "kinds": .array(
                kinds.map { kind in
                    var fields: [String: JSONValue] = ["id": .string(kind.id), "name": .string(kind.name)]
                    if kind.isDefault { fields["default"] = .bool(true) }
                    return .object(fields)
                })
        ]
    }

    /// Returns the `limits` field of the agents list: each agent's fullest plan limit, as the Mac's sidebar shows it
    /// at its foot and by its settings. None while Kelp doesn't read the plans, or when the Mac can't say.
    func limits() async -> [JSONValue] {
        guard settings[SettingKeys.readPlans] else { return [] }
        let usage: UsageGet.Result
        do { usage = try await call(UsageGet(cachedTokens: true)) } catch {
            Log.session.error("reading the plan limits for a phone: \(error.localizedDescription, privacy: .public)")
            return []
        }
        return PhoneLimits.shares(
            usage, hidden: settings[SettingKeys.usageHiddenAgents],
            fullestOnly: settings[SettingKeys.usageLimits] == "fullest"
        ) { id in
            let name = Log.session.attempt("reading a manifest") {
                try setup.manifest(id, command: nil, fallbackArgv: []).name
            }
            return PhoneLimits.short(name ?? id)
        }
    }

    /// Finds each project's icon file where the sidebar finds it (`IconSearch`, or for a remote project the copy kept
    /// in its folder on this Mac). It looks again after five minutes. Limit: an SVG can't be used here, since nothing
    /// in kelpd draws it.
    private func findIcons(_ projects: [Repo]) async {
        let now = Date()
        let stale = projects.map(\.path).filter { now.timeIntervalSince(iconFiles[$0]?.found ?? .distantPast) > 300 }
        guard !stale.isEmpty else { return }
        let found = await offloaded {
            stale.map { path -> (String, String?) in
                let kept = FileManager.default.names(in: path + "/.kelp-icon").first.map { path + "/.kelp-icon/" + $0 }
                let file = kept ?? IconSearch.find(in: path)
                return (path, file.flatMap { $0.lowercased().hasSuffix(".svg") ? nil : $0 })
            }
        }
        for (path, file) in found ?? [] { iconFiles[path] = (file, now) }
    }

    /// Answers the paths `projects/<id>/…`: its icon, agents, tasks and panels.
    func answer(_ method: String, project id: String, _ what: String, _ sent: JSONValue?) async -> Reply {
        guard let repo = projects().first(where: { $0.id == id }) else { return .failed(404, "No such project.") }
        switch (method, what) {
        case ("GET", "icon"):
            await findIcons([repo])
            let png = await offloaded { [file = iconFiles[repo.path]?.file] in
                file.flatMap { FileManager.default.contents(atPath: $0) }.flatMap { PhoneIcon.png(from: $0) }
            }
            guard let png = png ?? nil else { return .failed(404, "It has no icon.") }
            return Reply(
                status: 200,
                body: .object(["type": .string("image/png"), "data": .string(png.base64EncodedString())]))
        case ("POST", "agents"):
            guard settings[SettingKeys.phoneStartAgents] else {
                return .failed(403, "Starting agents from a phone is turned off in Kelp's Settings.")
            }
            let prompt = sent?["prompt"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let kind = sent?["agent"]?.string, !prompt.isEmpty, await kinds().contains(where: { $0.id == kind })
            else { return .failed(400, "Send {\"agent\", \"prompt\"}.") }
            guard let workspace = firstWorkspace(of: repo) else {
                return .failed(409, "This project has no workspace.")
            }
            do {
                let started = try await call(SessionCreate(worktreeId: workspace.id, agent: kind, prompt: prompt))
                return Reply(status: 200, body: .object(["id": .string(started.id)]))
            } catch { return .failed(error) }
        case ("GET", "tasks"): return Reply(status: 200, body: .object(["tasks": .array(await openTasks(of: repo))]))
        case ("POST", "tasks"):
            let text = sent?["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return .failed(400, "Send {\"text\"}.") }
            do {
                let made = try await call(TaskAdd(repoId: repo.id, text: text))
                return Reply(status: 200, body: .object(["id": .string(made.task.id ?? "")]))
            } catch { return .failed(error) }
        case ("POST", "taskrun"): return await runTask(in: repo, sent)
        case ("GET", "panel"): return await panelRows(in: repo, sent)
        case ("POST", "panelrun"): return await runPanelAction(in: repo, sent)
        default: return .failed(404, "No such path.")
        }
    }

    /// The project's open tasks, as the Tasks tab's Open list holds them, with what each one's newest chat does.
    private func openTasks(of repo: Repo) async -> [JSONValue] {
        let store = store
        let pages = await offloaded { TaskStore.pages(root: repo.path) } ?? []
        return pages.flatMap { page in
            page.tasks.filter { $0.state == .open && $0.depth == 0 }.map { task in
                let chat = task.chats?.last.flatMap { id in
                    Log.session.attempt("reading a task's chat") { try store.session(id) } ?? nil
                }
                return JSONValue.object([
                    "id": .string(task.id ?? ""), "line": .int(task.line), "text": .string(task.title),
                    "page": .string(page.title), "path": .string(page.path),
                    "section": task.section.map(JSONValue.string) ?? .null,
                    "proposed": .bool(task.proposed == true),
                    "status": chat.map { .string($0.status.rawValue) } ?? .null
                ])
            }
        }
    }

    /// Starts an agent on a task (`path`, `id` or `line`), as ▶ does in Kelp: in the project's first workspace, told
    /// the task, with KELP_TASK set, its chat linked to the line. A task an agent proposed is the person's to take in
    /// Kelp first. Once the agent has started the reply says so, even when linking its chat fails.
    private func runTask(in repo: Repo, _ sent: JSONValue?) async -> Reply {
        guard settings[SettingKeys.phoneStartAgents] else {
            return .failed(403, "Starting agents from a phone is turned off in Kelp's Settings.")
        }
        guard let path = sent?["path"]?.string, let kind = sent?["agent"]?.string,
            await kinds().contains(where: { $0.id == kind }), Paths.inside(path, Artifacts.dir(root: repo.path).path)
        else { return .failed(400, "Send {\"path\", \"id\", \"agent\"}.") }
        guard let workspace = firstWorkspace(of: repo) else { return .failed(409, "This project has no workspace.") }
        let ref = TaskRef(id: sent?["id"]?.string, line: sent?["line"]?.int)
        do {
            guard let task = try await call(TaskChange(path: path, task: ref)), let id = task.id else {
                return .failed(404, "No such task.")
            }
            guard task.proposed != true else {
                return .failed(403, "An agent proposed this task: take it in Kelp's Tasks first.")
            }
            var create = SessionCreate(worktreeId: workspace.id, agent: kind, prompt: TaskLines.brief(task, page: path))
            create.env = ["KELP_TASK": id]
            let started = try await call(create)
            // The agent runs now: a line that can't take its chat is logged, and the phone isn't told to try again.
            do {
                _ = try await call(TaskChange(path: path, task: TaskRef(id: id), chat: started.id))
            } catch { Log.session.error("linking a phone's chat to its task: \(error)") }
            return Reply(status: 200, body: .object(["id": .string(started.id)]))
        } catch { return .failed(error) }
    }

    /// The conversation fields of GET agents/<id>. The relay passes at most a megabyte. They carry a fingerprint,
    /// `conversation`; a phone that sends the one it shows as `seen` gets only `same` back while nothing changed, so a
    /// working agent's page, read every few seconds, doesn't fetch the whole conversation each time.
    /// Limit: the fingerprint is the daemon's own hash, so a restart sends the conversation once more.
    func conversationFields(of session: Session, seen: String? = nil) async -> [String: JSONValue] {
        let conversations = conversations, running = live[session.id]
        let read = await offloaded { conversations.phoneConversation(of: session, live: running, steps: true) }
        guard var detail = read else { return ["lastReply": .null] }
        // How the chat's switch stands goes beside the fingerprint: it can change while the words don't.
        var saying = ""
        let language = translate(&detail.turns, saying: &saying, of: session).map { ["translate": $0] } ?? [:]
        let reply = detail.reply.map { JSONValue.string(String($0.suffix(200_000))) }
        var fields: [String: JSONValue] = ["lastReply": reply ?? .null]
        if !detail.turns.isEmpty {
            fields["turns"] = .array(Self.shown(detail.turns, in: session.cwd, asks: session.status == .waiting))
        }
        // Nothing to show: the page says Kelp can't read this agent's conversation, unless it is one Kelp reads and
        // there is nothing in it yet.
        guard fields != ["lastReply": .null] else {
            return Session.readsTurns(of: session.agent)
                ? fields : ["lastReply": .null, "unreadable": .bool(true)]
        }
        let print = String(UInt(bitPattern: fields.hashValue), radix: 36)
        if print == seen { return ["conversation": .string(print), "same": .bool(true)].merging(language) { $1 } }
        fields["conversation"] = .string(print)
        return fields.merging(language) { $1 }
    }

    /// The turns as the page reads them, each run of tools with its steps: the tool, and what it was given on one line,
    /// a file by its path in the project (`folder`).
    /// Limit: 64 KB of steps, the newest runs' first, so a long conversation still fits the relay's megabyte. An older
    /// run has its line alone. While the agent `asks`, the call it asks for hasn't run.
    static func shown(
        _ turns: [ConversationTurns.Turn], in folder: String, room: Int = 64 << 10, asks: Bool = false
    ) -> [JSONValue] {
        var left = room, turns = turns
        if asks, let last = turns.indices.last, let deeds = turns[last].askingDeeds { turns[last].deeds = deeds }
        return turns.reversed().map { turn -> JSONValue in
            guard case .object(var fields) = turn.shown, let steps = turn.steps, left > 0 else { return turn.shown }
            let lines = steps.map { step -> JSONValue in
                let detail = String((Paths.relative(step.detail, to: folder) ?? step.detail).prefix(200))
                left -= step.tool.utf8.count + detail.utf8.count + 32   // the names of its fields
                var line: [String: JSONValue] = ["tool": .string(step.tool), "detail": .string(detail)]
                if step.failed == true { line["failed"] = .bool(true) }
                line["notRun"] = (step.notRun?.rawValue).map(JSONValue.string)
                return .object(line)
            }
            guard left >= 0 else { return turn.shown }
            fields["steps"] = .array(lines)
            return .object(fields)
        }.reversed()
    }
}

extension ConversationTurns.Turn {
    /// The turn as the page reads it.
    var shown: JSONValue {
        let text = role == .user ? TaskBrief.shown(text) : text
        var fields: [String: JSONValue] = ["role": .string(role.rawValue), "text": .string(text)]
        if let at { fields["at"] = .string(at) }
        // The page says a run of steps in its own language, by what it counts.
        fields["deeds"] = deeds.map { deeds in
            .array(
                deeds.map { deed in
                    var one: [String: JSONValue] = ["kind": .string(deed.kind.rawValue), "count": .int(deed.count)]
                    one["names"] = deed.names.map { .array($0.map(JSONValue.string)) }
                    return .object(one)
                })
        }
        return .object(fields)
    }
}
