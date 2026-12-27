import Core
import Foundation
import GRDB

/// What an agent's program may do with a method. Each handler says it once (`Answered.agents`, beside its `fence`).
/// Everything else is the user's alone (commits, pushes, PRs, CI, trackers, credentials, projects, scripts, the daemon
/// itself), so a method that says nothing is closed to agents.
enum AgentAccess {
    /// The method is the user's alone.
    case none
    /// The method only reads, so the workspace it names may be any one (a review of another branch, a status).
    case reads
    /// The method acts, so every session and workspace it names, in any field, must be the agent's own
    /// (`Store.named(by:)`, `Store.workspaces(namedBy:)`). Each method still has its own rules as well (`actsOn`,
    /// `inWorkspace`, …).
    case acts
}

/// What an agent's program may reach: the methods it may call (`methods`, kept beside the daemon's table of methods),
/// and the rules every call is held to (`allow`, which `Daemon.allow` asks for every call).
enum AgentRules {
    /// Checks what `caller` may reach with this call (`Daemon.allow`, which every path asks).
    /// A report comes from inside a session, told by its process tree, and only for that session. A program an agent
    /// runs, or runs in a terminal the agent started, reads, types into, stops and answers for only the sessions that
    /// agent started. The daemon knows who started what (`parent`, `startedBy`, `origin`) from the caller's process.
    /// Any session a call names, in any of its fields, counts, so a method needn't remember to say so. These are held
    /// to the same rules with no session of their own: a program the daemon started (an extension's, a git hook), a
    /// program gone before it was looked at, and a program Kelp can't tell is the user's (`Caller.detached`). A program
    /// under an agent the user typed into a terminal (`Caller.typedAgent`) is held to them as that terminal's agent. A
    /// program whose own session's record is gone (the old session of a restart) is held to them as an agent in no
    /// session (`forAnAgent`). The user's own terminals, and programs under an app, drive any session.
    /// Limit (docs/architecture.md): this doesn't cover a program that has an app start a program for the user to watch
    /// (`open -a Terminal`), or files left for the user to run.
    static func allow(_ method: any Answered, caller: Caller, _ check: FenceCheck) throws {
        try check.allow(method, caller)
    }
}

/// What `AgentRules.allow` reads: the records, the sessions running now (to see one that asks a question), and the
/// databases an agent may use (for a database tab).
struct FenceCheck {
    let store: Store, live: SessionTable, databases: Databases, settings: SettingsStore
    /// Whether the user talks to Agents Overview (`SettingKeys.overviewTalk`). Off, its chat is an agent as any other.
    var talks: Bool { settings[SettingKeys.overviewTalk] != "off" }

    /// A report, hook or comment that names another session than the caller's.
    static let speaksForItself =
        "A session speaks only for itself: name your own session (`$KELP_SESSION`), not another's."

    fileprivate func allow(_ method: any Answered, _ caller: Caller) throws {
        if method is ClientAuth { return try allowSignIn(caller) }
        switch caller {
        case .user: return
        case .session(let own):
            if let id = method.fence.reportsFor, own != id {
                throw RPCError.refused(Self.speaksForItself)
            }
            guard try store.forAnAgent(own) else { return }
            try allowAgent(method, own: own)
        case .typedAgent(let own):
            if let id = method.fence.reportsFor, own != id {
                throw RPCError.refused(Self.speaksForItself)
            }
            try allowAgent(method, own: own, typed: true)
        case .unknown:
            // A caller is looked up as it connects, so a hook that waits for its answer is always found. A caller gone
            // by then handed its connection on, which is how a program would speak for a session not its own.
            try allowAgent(
                method, own: Callers.unknown,
                or: "Kelp couldn't tell which program sent this (it ended as it connected), so it may not do that.")
        case .kelpd:
            try allowAgent(
                method, own: Callers.ownProgram,
                or:
                    "A program Kelp runs (an extension's command or event, a repo's git hook) may not do that: it has no session to act for."
            )
        case .detached:
            try allowAgent(
                method, own: Callers.detached,
                or: "Kelp can't tell this program is yours (it runs outside every terminal and app: in the background, "
                    + "a launchd job, a tmux pane out of sight), so it's held to an agent's rules: run it from a terminal of yours."
            )
        case .client(let grant):
            // Only these two calls, never session.choose, raw input or a session-wide permission. Both handlers
            // match the live session's workspace to the one checked here, including at the point of delivery.
            if let workspace = (method as? SessionApproval)?.worktreeId ?? (method as? SessionDecide)?.worktreeId {
                guard grant.approvals == true, try lets(grant, into: workspace) else {
                    throw RPCError.refused("This client has no permission to answer tool requests in this project.")
                }
                return
            }
            try allowAgent(
                method, own: Caller.client + grant.id, grant: grant,
                or: "“\(grant.name)” is a background client, held to an agent's rules in the projects the user let "
                    + "it into."
            )
        }
    }

    /// Only a program outside every session signs in as a background client, so a token left in a session's reach lets
    /// nothing there act as the client.
    /// Limit (docs/architecture.md): a program that leaves its session behind (a double fork with `setsid`) is such a
    /// program too (`Caller.detached`).
    private func allowSignIn(_ caller: Caller) throws {
        switch caller {
        case .user, .detached: return
        case .client: throw RPCError.refused("This connection is signed in as a background client already.")
        case .session, .typedAgent, .kelpd, .unknown:
            throw RPCError.refused("Only a program outside Kelp's sessions signs in as a background client.")
        }
    }

    /// Checks a caller with no session of its own (`Caller.kelpd` and the like). It may send no report and is held to
    /// an agent's rules. A refusal says `why` first, then the rule's own words (`SessionCreate`'s tmux…). Any other
    /// error (from the store) is thrown as it is.
    func allowAgent(_ method: any Answered, own: String, grant: ClientGrant? = nil, or why: String) throws {
        if method.fence.reportsFor != nil { throw RPCError.refused(why) }
        do { try allowAgent(method, own: own, grant: grant) } catch let error as RPCError where error.isRefusal {
            throw RPCError.refused(why + " " + error.message)
        }
    }

    private static func notItsOwn(_ method: any Answered) -> RPCError {
        RPCError.refused(
            method is SessionText
                ? "The user hasn't given you that chat, or it's closed: ask them to choose Copy Link in its menu in "
                    + "Kelp and paste it to you."
                : "An agent acts only on its own session and the sessions it started: start one with `kelp session "
                    + "new`, or ask the user to do this one.")
    }

    /// Whether `workspace` is in a project the user let a background client into.
    private func lets(_ grant: ClientGrant?, into workspace: String?) throws -> Bool {
        guard let grant, let workspace, let record = try store.worktree(RepoKey.parts(workspace)?.id ?? workspace)
        else { return false }
        return grant.repos.contains(record.repoId)
    }

    /// Refuses what an agent may not choose for a session it starts.
    private func checkLaunch(_ method: any Answered, by me: Session?) throws {
        // The user picks between their accounts (`accounts.*`), so what an agent starts runs under the agent's own.
        if let launch = method as? any LaunchOptions, let profile = launch.profile,
            profile != me?.profile
        {
            throw RPCError.refused(
                "An agent starts sessions under its own account, not another of the user's: leave out `profile`, or "
                    + "ask the user to start it from Kelp's window.")
        }
        // The same account picked another way: a variable that points the agent at another account's folder.
        if let env = (method as? SessionCreate)?.env,
            let key = env.keys.sorted().first(where: AgentHome.variables.contains)
        {
            throw RPCError.refused(
                "An agent starts sessions under its own account: leave \(key) out of `env`, or ask the user to start "
                    + "it from Kelp's window.")
        }
        // With `openURLs`, the first local page the session prints opens by itself as a plain page tab, logged in as
        // the user. `UIOpen` refuses an agent that for the same reason, so an agent opens what it serves with cookies
        // of its own.
        if (method as? any LaunchOptions)?.openURLs == true {
            throw RPCError.refused(
                "A page that opens by itself (`openURLs`) is logged in as the user: leave it out, and open what the "
                    + "session serves with `kelp browser open <url>`, which gives it cookies of its own.")
        }
    }

    /// Refuses what a program run by an agent (or by the daemon, when `own` is `Callers.ownProgram`) may not do.
    /// `typed` means an agent the user typed into `own`, one of the user's terminals. Such an agent reaches only what
    /// it started there (its lineage carries `typed:`), not everything the user started from that terminal.
    /// `grant` is a background client's: it reaches what it started (`client:`), and in the projects the user let it
    /// into it also starts sessions and workspaces, and reads and shows any session.
    func allowAgent(_ method: any Answered, own: String, typed: Bool = false, grant: ClientGrant? = nil) throws {
        // What these two started carries their mark, as it isn't in a session of their own.
        let mark = typed ? Caller.typed + own : grant == nil ? nil : own
        if method.fence.signs, method.fence.reportsFor == nil {
            throw RPCError.refused(
                "What an agent writes for others says it's an agent's: run it from the agent's terminal, which names its session."
            )
        }
        func reaches(_ id: String) throws -> Bool { try store.started(id, by: own, mark: mark) }
        let me = try store.session(own)
        let overview = talks && !typed && me?.role == .overview ? OverviewRules(rights: live[own]?.turnRights) : nil
        if let refusal = method.fence.notForAgents { throw RPCError.refused(refusal) }
        if method.fence.answersQuestion {
            throw RPCError.refused(
                "An agent's question is the user's to answer: in Kelp's window, or `kelp agents` in a terminal of theirs."
            )
        }
        let name = type(of: method).name
        guard
            AgentRules.methods.contains(name)
                || overview != nil && (OverviewRules.asks.contains(name) || name == OverviewRules.follows)
        else {
            throw RPCError.refused(
                "“\(name)” is the user's: an agent's program may call only what agents use (AgentRules.methods).")
        }
        try overview?.check(method, own: own)
        if let id = method.fence.typesInto, live[id]?.asksSomething == true {
            throw RPCError.refused(
                "That session asks a question, the user's to answer; send again once it's answered, or tell the user "
                    + "what you'd answer.")
        }
        try checkLaunch(method, by: me)
        // Run Again runs what the user ran, on the user's click only.
        if (method as? SessionRestart)?.runAgain == true {
            throw RPCError.refused(
                "Run Again is the user's alone: restart without `runAgain`, then send the command.")
        }
        // A typed agent's own session is the user's terminal it was typed into. The agent may name that session as
        // anything in it would (a child's parent, its reports, its tab), but it neither types into it nor acts on it
        // (Stop, Restart, a question there).
        func itsOwn(_ id: String) -> Bool {
            id == own && !(typed && (id == method.fence.typesInto || id == method.fence.actsOn))
        }
        for id in Set([method.fence.actsOn, method.fence.shows].compactMap { $0 } + (try store.named(by: method)))
        where !itsOwn(id) {
            let onlySees = AgentRules.reads.contains(name) || id == method.fence.shows
            if let session = try store.session(id), overview?.reaches(session, with: method) == true { continue }
            guard
                try reaches(id) || onlySees && lets(grant, into: store.session(id)?.worktreeId)
                    || method is SessionText && store.gave(id, to: own)
            else { throw Self.notItsOwn(method) }
        }
        // This checks every workspace that an acting call names, in any field, so no method has to remember to say it.
        // `inWorkspace` is for what the walk can't see (the workspace on screen, `""`) and for a read held to the
        // agent's own workspace (a fetch).
        let held = try method.fence.writesInFolder.flatMap { folder in
            IDE.workspace(
                cwd: folder, among: try store.worktrees().filter { !$0.archived },
                own: try store.session(own)?.worktreeId)?.id
        }
        let workspaces = Set(
            [method.fence.inWorkspace, held].compactMap { $0 }
                + (AgentRules.reads.contains(name) ? [] : try store.workspaces(namedBy: method)))
        let startsOrShows = method is SessionCreate || method.fence.shows != nil
        for workspace in workspaces where try !store.works(own, in: workspace, mark: mark) {
            if try startsOrShows && lets(grant, into: workspace) || overview?.worksAnywhere(with: method) == true {
                continue
            }
            throw RPCError.refused(
                "An agent works only in its own workspace: make one with `kelp worktree create <branch>`, or ask the "
                    + "user to do this there.")
        }
        // A database tab reads its tables and rows as the user, and `kelp shot` hands the agent the picture. So an
        // agent opens a tab only of a database it may read itself (`Databases.connection`: what `db.list` gives it).
        // That excludes an address from the project's files that the user hasn't opened yet, which the tab would have
        // kelpd dial, and a database whose structure only agents see, whose rows the tab shows. A refusal says why.
        if let tab = (method as? UIOpen).flatMap({ DatabaseTabURI.parts($0.uri) }) {
            do {
                if try databases.connection(tab.worktree, tab.name, agent: true).database.agentAccess == .structure {
                    throw RPCError.refused("\(tab.name) shows agents its structure only: a tab would show its rows.")
                }
                // A comparison tab reads the original too (`db.diff` as the user), so the agent must be allowed to read
                // it, as `kelp db diff` checks
                if tab.query?.hasPrefix("compare=") == true {
                    _ = try databases.pair(tab.worktree, tab.name, agent: true)
                }
            } catch let error as RPCError where !error.isRefusal {
                throw RPCError.refused("An agent opens a tab only of a database it may use: `kelp db list` says which.")
            }
        }
        if overview == nil, let repo = method.fence.makesInProject, grant?.repos.contains(repo) != true,
            try !store.worktrees(repo: repo).contains(where: {
                try store.works(own, in: $0.id, mark: mark)
            })
        {
            throw RPCError.refused(
                "An agent makes workspaces only in the project it works in: make it there, or ask the user to "
                    + "make one in the other project.")
        }
        // It works wherever it starts an agent, so this keeps a workspace of the user's from going with that agent.
        if overview != nil, let remove = method as? WorktreeRemove, try !store.made(remove.id, by: own) {
            throw RPCError.refused(
                "Agents Overview removes only a workspace it made: ask to put it away, `kelp worktree archive`.")
        }
        if let ending = method.fence.ends, overview == nil || !OverviewRules.asks.contains(name),
            try store.ending(ending).contains(where: { session in
                try (typed || session != own) && !reaches(session)
            })
        {
            throw RPCError.refused(
                "An agent ends only its own sessions and the ones it started: ask the user to end the others.")
        }
    }
}

/// What the fence (`AgentRules.allow`) reads about a call: the sessions and workspaces it names, where an agent works,
/// and what a removal ends. All of it is read from the records, as `lineage` is.
extension Store {
    /// The sessions a call names, in any field: an `id`, a `session`, a `parent`, a list of them, or a field inside a
    /// struct or an enum, in turn. What an agent's call may reach is decided by what it names, so no method has to
    /// remember to declare it. Free-form JSON (`JSONValue`: a setting's value, a command's args) and raw bytes name no
    /// session.
    func named(by params: Any) throws -> [String] {
        return try ids(params).filter { try session($0) != nil }
    }

    /// The workspaces a call names, in any field, as `named(by:)` finds sessions.
    func workspaces(namedBy params: Any) throws -> [String] { try ids(params).filter { try worktree($0) != nil } }

    /// Every id-shaped string in a call's params, at any depth (`named(by:)`'s walk).
    private func ids(_ params: Any) throws -> [String] {
        func strings(_ value: Any, depth: Int) throws -> [String] {
            if let string = value as? String { return [string] }
            guard !(value is JSONValue), !(value is Data) else { return [] }
            let parts = Mirror(reflecting: value).children
            // Params nested deeper than any method's are refused, not taken to name nobody.
            guard depth < 6 || parts.isEmpty else {
                throw RPCError.refused(
                    "Kelp can't tell which sessions this call names: its params nest deeper than any method's. Send "
                        + "the method's own fields.")
            }
            return try parts.flatMap { try strings($0.value, depth: depth + 1) }
        }
        // A repository inside a workspace's folder (`RepoKey`) names that workspace, and a chat's own branch folder
        // (`Session.branchKey`) names that chat's session.
        func named(_ key: String) -> String {
            let id = RepoKey.parts(key)?.id ?? key
            return id.hasPrefix(Session.branchKeyPrefix) ? String(id.dropFirst(Session.branchKeyPrefix.count)) : id
        }
        return try strings(params, depth: 0).map(named).filter { UUID(uuidString: $0) != nil }
    }

    /// Whether an agent may work in `workspace`. It may in the workspace of `own` or of a session that started it, in a
    /// workspace they made, and in one where a session `own` started works (it could only start one there in those).
    /// With a `mark` (`typed:<own>`), an agent typed into `own` (the user's terminal) may work in that terminal's
    /// workspace, where it runs, and in the ones it made or started a session in. It may not work in those the user
    /// made or worked in from that terminal. A background client (`client:<id>`) has only the ones it made or started
    /// a session in.
    func works(_ own: String, in place: String, mark: String? = nil) throws -> Bool {
        let workspace = RepoKey.parts(place)?.id ?? place   // a repository in its folder (`RepoKey`) is the workspace
        let line = try lineage(own)
        if line.contains(where: { $0.worktreeId == workspace }) { return true }
        let maker = try worktree(workspace)?.madeBy
        if let mark {
            if maker == mark { return true }
        } else if let makerSession = Caller.session(of: maker), line.contains(where: { $0.id == makerSession }) {
            return true
        }
        return try sessions(in: [workspace]).contains { try started($0.id, by: own, mark: mark) }
    }

    /// Whether `own` started the session `id`, or it is `own`. A caller with a `mark` is known by what its sessions
    /// carry instead (`Session.origin`).
    func started(_ id: String, by own: String, mark: String?) throws -> Bool {
        try lineage(id).contains { mark == nil ? $0.id == own : $0.origin == mark }
    }

    /// Whether the session `own` made the workspace itself (`kelp worktree create`).
    func made(_ workspace: String, by own: String) throws -> Bool {
        Caller.session(of: try worktree(workspace)?.madeBy) == own
    }

    /// Whether the user gave the chat `id` to `reader` to read (`session.give`), and it isn't closed.
    func gave(_ id: String, to reader: String) throws -> Bool {
        guard let given = try session(reader)?.given, let chat = try session(id) else { return false }
        return chat.status != .exited && given.contains(where: chat.goes(by:))
    }

    /// The sessions that removing `target` ends: those of the workspace, or of every workspace in the project.
    func ending(_ target: Ending) throws -> [String] {
        let ids: Set<String> =
            switch target {
            case .workspace(let workspace): [workspace]
            case .project(let repo): Set(try worktrees(repo: repo).map(\.id))
            }
        return try sessions(in: ids).map(\.id)
    }

    /// The sessions in these workspaces, read by a query, so an agent's call reads only those, not every session kept.
    private func sessions(in workspaces: Set<String>) throws -> [Session] {
        try db.read { try Session.filter(workspaces.contains(Column("worktreeId"))).fetchAll($0) }
    }
}
