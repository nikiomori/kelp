// Parts of `Sessions` a service is handed instead of all of it, so its handlers reach only those.
import Agents
import Core
import Foundation

/// What a workspace does with its sessions: starts the ones its .kelp.yaml and its runs name, pauses them before it goes
/// away and lets go of their records then, and reads what runs in it. It never wakes, types into, restarts, moves or
/// hands off a session, because `Workspaces` keeps only this, not all of `Sessions`.
protocol WorkspaceSessions: Sendable {
    var setup: SessionSetup { get }
    var live: SessionTable { get }
    var turns: Turns { get }
    var events: ExtensionEvents { get }
    var settings: SettingsStore { get }
    var branchPrefix: String { get }
    func spawn(cwd: String, manifest: AgentManifest, worktreeId: String?, _ launch: Sessions.Launch) throws -> Session
    func pauseSessions(of wid: String) throws
    func discard(_ all: [Session], keepTmux: Bool)
}

extension WorkspaceSessions {
    func spawn(cwd: String, manifest: AgentManifest, worktreeId: String?) throws -> Session {
        try spawn(cwd: cwd, manifest: manifest, worktreeId: worktreeId, Sessions.Launch())
    }
    func discard(_ all: [Session]) { discard(all, keepTmux: false) }
    func existing(_ id: String) -> LiveSession? { live[id] }
}

/// What asking the user on an agent's row takes (a page it wants opened, a machine it would make): who calls, the
/// agent's session, and the question's wait.
struct AgentAsks: Sendable {
    let store: Store, live: SessionTable, permissions: PermissionWaits, clients: Clients
    func existing(_ id: String) -> LiveSession? { live[id] }

    /// Agents Overview's chat when the call is its own: what is the user's it has to ask for. nil for any other caller,
    /// which the rules hold to its own sessions and workspaces.
    func overview() throws -> LiveSession? {
        guard case .some(let id?) = store.agent(origin: Sessions.asker), try store.session(id)?.role == .overview
        else { return nil }
        guard let chat = live[id] else { throw RPCError.refused("Agents Overview's chat has ended.") }
        return chat
    }

    /// Asks on Agents Overview's row for something of the user's (`OverviewAsk`), and throws unless they allowed it.
    func allow(_ ask: OverviewAsk, from overview: LiveSession, to what: String, conn: Int) async throws {
        try await allow(
            overview, ask.question, run: ask.run, to: what, within: GitHubPRMerge.answerWithin,
            asker: clients.connection(conn)?.peerPID)
    }

    /// Asks on the agent's row whether it may do `what`, and throws unless the user allowed it. After a Deny, or no
    /// answer, it isn't asked again until the agent's turn ends.
    func allow(
        _ session: LiveSession, _ question: String, run: String, to what: String,
        within seconds: TimeInterval = UIBrowserAsk.wait, asker: pid_t?
    ) async throws {
        let id = session.snapshot.id, denials = permissions.denied
        let denied = RPCError.refused("The user didn't let you \(what): go on without it.")
        guard denials.withLock({ $0[id]?.contains(run) != true }) else { throw denied }
        let answer = await permissions.waitForKelp(
            session, question: question, within: seconds, asker: asker, run: run)
        guard answer != "allow" else { return }
        // A command cut short (a tool's time limit) didn't hear a Deny: the chat may ask again.
        guard answer != PermissionWaits.askerGone else {
            throw RPCError.refused("Your command ended before the user answered whether you may \(what): ask again.")
        }
        _ = denials.withLock { $0[id, default: []].insert(run) }
        guard answer == "deny" else {
            throw RPCError.refused(
                "Nobody answered whether you may \(what): ask them in your chat, or go on without it.")
        }
        throw denied
    }
}
