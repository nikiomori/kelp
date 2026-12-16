import Core
import Foundation

/// Fence enforcement for authenticated scoped local clients (`Caller.client`). Every call is checked against a strict
/// capability allowlist, the grant's project allowlist, and client session lineage.
enum ClientRules {
    /// The capability a scoped local client needs to call `methodName`, or nil when the method is never available to
    /// local clients (permission answers, git push/merge, PR merges, phone/client/trust/account management).
    static func capability(for methodName: String) -> ClientCapability? {
        switch methodName {
        case Ping.name, DaemonInfo.name, ClientEvents.name, RepoList.name, WorktreeList.name,
            SessionList.name, SessionContext.name, SessionContextWindow.name, SessionRead.name,
            SessionFind.name, SessionWhy.name, SessionLastReply.name, GitStatus.name, GitDiff.name,
            UsageAgents.name, UIStateGet.name:
            .read
        case WorktreeCreate.name, WorkspaceCreate.name, SessionCreate.name:
            .launch
        case SessionSend.name, SessionWrite.name, SessionKill.name, SessionRestart.name, SessionRename.name:
            .send
        case UIOpen.name:
            .uiOpen
        default:
            nil
        }
    }

    /// Checks whether `caller` may perform `client.auth`. Only a connection outside Kelp sessions (`.user` or
    /// `.detached`) may authenticate; active sessions, typed agents, daemon programs, and already-authenticated clients
    /// are refused so an agent cannot escalate using a leaked token.
    static func allowAuth(caller: Caller) throws {
        switch caller {
        case .user, .detached: return
        case .session, .typedAgent:
            throw RPCError.refused("A session may not authenticate as a local client: run outside Kelp sessions.")
        case .client:
            throw RPCError.refused("This connection is already authenticated as a local client.")
        case .kelpd:
            throw RPCError.refused("A program Kelp runs may not authenticate as a local client.")
        case .unknown:
            throw RPCError.refused(
                "Kelp couldn't tell which program sent this, so it may not authenticate as a local client.")
        }
    }

    /// Enforces capability, project allowlist, and lineage rules for a `.client(grant)` caller.
    static func allow(_ method: any Answered, grant: ClientGrant, store: Store, live: SessionTable) throws {
        if method.fence.reportsFor != nil {
            throw RPCError.refused("A local client may not report status for a session.")
        }
        if method.fence.signs {
            throw RPCError.refused("A local client may not sign review comments.")
        }
        if method.fence.answersQuestion {
            throw RPCError.refused(
                "An agent's question is the user's to answer: in Kelp's window, or `kelp agents` in a terminal.")
        }
        if let refusal = method.fence.notForAgents { throw RPCError.refused(refusal) }
        if (method as? any LaunchOptions)?.profile != nil {
            throw RPCError.refused(
                "A local client starts sessions under the default account, not another of the user's.")
        }
        if (method as? any LaunchOptions)?.openURLs == true {
            throw RPCError.refused("A local client may not open user-logged-in pages automatically (`openURLs`).")
        }
        if let id = method.fence.typesInto, live[id]?.asksSomething == true {
            throw RPCError.refused(
                "That session asks a question, the user's to answer; send again once it's answered, or tell the user "
                    + "what you'd answer.")
        }
        let name = type(of: method).name
        guard let needed = capability(for: name) else {
            throw RPCError.refused("“\(name)” is not available to scoped local clients.")
        }
        guard grant.capabilities.contains(needed) else {
            throw RPCError.refused(
                "Client “\(grant.name)” lacks the “\(needed.rawValue)” capability for “\(name)”.")
        }
        let allowedRepos = Set(grant.repos)
        func allowsWorkspace(_ place: String) throws -> Bool {
            let workspace = RepoKey.parts(place)?.id ?? place
            guard let record = try store.worktree(workspace) else { return false }
            return allowedRepos.contains(record.repoId)
        }
        func ownsSession(_ sessionId: String) throws -> Bool {
            try store.lineage(sessionId).contains { Caller.started($0.origin, byClient: grant.id) }
        }
        switch needed {
        case .uiOpen:
            try checkUIOpen(method, grant: grant, store: store, allowsWorkspace: allowsWorkspace)
        case .read:
            try checkRead(
                method, grant: grant, allowedRepos: allowedRepos, store: store,
                allowsWorkspace: allowsWorkspace, ownsSession: ownsSession)
        case .launch:
            try checkLaunch(
                method, grant: grant, allowedRepos: allowedRepos, store: store,
                allowsWorkspace: allowsWorkspace, ownsSession: ownsSession)
        case .send:
            try checkSend(
                method, grant: grant, store: store,
                allowsWorkspace: allowsWorkspace, ownsSession: ownsSession)
        }
    }

    private static func checkUIOpen(
        _ method: any Answered, grant: ClientGrant, store: Store,
        allowsWorkspace: (String) throws -> Bool
    ) throws {
        guard let open = method as? UIOpen else {
            throw RPCError.refused("Scoped local clients may only open session tabs via ui.open.")
        }
        let scheme = open.uri.firstIndex(of: ":").map { open.uri[..<$0].lowercased() } ?? "file"
        guard scheme == "session", let sessionId = open.fence.shows, !sessionId.isEmpty else {
            throw RPCError.refused("A local client may open only `session:<id>` tabs.")
        }
        guard let session = try store.session(sessionId), let worktreeId = session.worktreeId,
            try allowsWorkspace(worktreeId)
        else {
            throw RPCError.refused("That session is not in a project allowed for client “\(grant.name)”.")
        }
        if let explicit = open.worktreeId, try !allowsWorkspace(explicit) {
            throw RPCError.refused("That workspace is not in a project allowed for client “\(grant.name)”.")
        }
    }

    private static func checkRead(
        _ method: any Answered, grant: ClientGrant, allowedRepos: Set<String>, store: Store,
        allowsWorkspace: (String) throws -> Bool, ownsSession: (String) throws -> Bool
    ) throws {
        if let list = method as? WorktreeList, let repoId = list.repoId, !allowedRepos.contains(repoId) {
            throw RPCError.refused("Project “\(repoId)” is not allowed for client “\(grant.name)”.")
        }
        let workspaces = Set([method.fence.inWorkspace].compactMap { $0 } + (try store.workspaces(namedBy: method)))
        for workspace in workspaces where try !allowsWorkspace(workspace) {
            throw RPCError.refused("That workspace is not in a project allowed for client “\(grant.name)”.")
        }
        for sessionId in Set(try store.named(by: method)) {
            let inAllowedRepo = try store.session(sessionId)?.worktreeId.map(allowsWorkspace) ?? false
            guard try inAllowedRepo || ownsSession(sessionId) else {
                throw RPCError.refused("That session is not in a project allowed for client “\(grant.name)”.")
            }
        }
    }

    private static func checkLaunch(
        _ method: any Answered, grant: ClientGrant, allowedRepos: Set<String>, store: Store,
        allowsWorkspace: (String) throws -> Bool, ownsSession: (String) throws -> Bool
    ) throws {
        if let repo = method.fence.makesInProject, !allowedRepos.contains(repo) {
            throw RPCError.refused("Client “\(grant.name)” may create workspaces only in its allowlisted projects.")
        }
        for sessionId in Set(try store.named(by: method)) where try !ownsSession(sessionId) {
            throw RPCError.refused("Client “\(grant.name)” may attach new sessions only to sessions it started.")
        }
        let folderWorkspace = try method.fence.writesInFolder.flatMap { folder in
            IDE.workspace(cwd: folder, among: try store.worktrees().filter { !$0.archived }, own: nil)?.id
        }
        if method.fence.writesInFolder != nil, folderWorkspace == nil {
            throw RPCError.refused(
                "Client “\(grant.name)” starts sessions only inside an allowlisted project's workspace.")
        }
        let workspaces = Set(
            [method.fence.inWorkspace, folderWorkspace].compactMap { $0 } + (try store.workspaces(namedBy: method)))
        if method is SessionCreate, workspaces.isEmpty {
            throw RPCError.refused(
                "Client “\(grant.name)” must name a workspace in an allowlisted project to start a session.")
        }
        for workspace in workspaces where try !allowsWorkspace(workspace) {
            throw RPCError.refused("That workspace is not in a project allowed for client “\(grant.name)”.")
        }
    }

    private static func checkSend(
        _ method: any Answered, grant: ClientGrant, store: Store,
        allowsWorkspace: (String) throws -> Bool, ownsSession: (String) throws -> Bool
    ) throws {
        let targets = Set(
            [method.fence.actsOn, method.fence.typesInto, method.fence.shows].compactMap { $0 }
                + (try store.named(by: method)))
        guard !targets.isEmpty else {
            throw RPCError.refused("Client “\(grant.name)” must name a session it started.")
        }
        for sessionId in targets where try !ownsSession(sessionId) {
            throw RPCError.refused(
                "Client “\(grant.name)” acts only on sessions it started, never on unrelated user sessions.")
        }
        if let ending = method.fence.ends, try store.ending(ending).contains(where: { try !ownsSession($0) }) {
            throw RPCError.refused("Client “\(grant.name)” ends only sessions it started.")
        }
        for workspace in Set(try store.workspaces(namedBy: method)) where try !allowsWorkspace(workspace) {
            throw RPCError.refused("That workspace is not in a project allowed for client “\(grant.name)”.")
        }
    }
}
