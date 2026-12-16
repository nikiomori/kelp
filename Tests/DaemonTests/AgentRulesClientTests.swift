import Core
import Foundation
import Testing

@testable import Daemon

// The agent rules' table (`whoMayDoWhat`), for scoped local clients (`Caller.client`): what each capability allows,
// how project allowlists and session lineage hold, and what is always refused (permission answers, pushes/merges,
// privilege escalation, and authenticating from inside an active session).

@Test func whoMayDoWhatAsALocalClient() throws {
    let records = try RuleRecords()
    defer { records.d.stop() }
    let otherProject = Repo(name: "other", path: "/tmp/other-client-project")
    try records.d.sessions.store.save(otherProject)
    let otherWorkspace = Worktree(repoId: otherProject.id, branch: "main", path: "/tmp/other-client-project")
    try records.d.sessions.store.save(otherWorkspace)
    let otherSession = Session(
        worktreeId: otherWorkspace.id, cwd: otherWorkspace.path, command: "claude", agent: "claude", title: "other")
    try records.d.sessions.store.save(otherSession)

    let fullGrant = ClientGrant(
        id: "grant-full", name: "assistant", repos: [records.repo.id],
        capabilities: [.read, .launch, .send, .uiOpen])
    let readOnlyGrant = ClientGrant(
        id: "grant-read", name: "reader", repos: [records.repo.id], capabilities: [.read])
    let launchOnlyGrant = ClientGrant(
        id: "grant-launch", name: "launcher", repos: [records.repo.id], capabilities: [.launch])

    let clientSession = try records.session { $0.origin = Caller.client(fullGrant).origin }
    let clientChild = try records.session {
        $0.origin = clientSession.id
        $0.parent = clientSession.id
    }
    let userSession = records.term
    let agentSession = try records.session { $0.agent = "claude" }

    let full = Caller.client(fullGrant)
    let readOnly = Caller.client(readOnlyGrant)
    let launchOnly = Caller.client(launchOnlyGrant)
    let typed = Caller.typedAgent(userSession.id)

    let table: [(Caller, any Answered, Bool, String)] = [
        // Allowed reads, launches, sends and ui.open within enrolled repo and client lineage
        (full, RepoList(), true, "lists projects"),
        (full, WorktreeList(repoId: records.repo.id), true, "lists workspaces in an enrolled repo"),
        (full, SessionList(), true, "lists sessions"),
        (full, GitDiff(id: records.wt.id), true, "reads diff in an enrolled repo"),
        (full, SessionRead(id: clientSession.id), true, "reads a session in an enrolled repo"),
        (full, UsageAgents(), true, "reads agent usage"),
        (full, WorktreeCreate(repoId: records.repo.id, branch: "feat/bot"), true, "creates worktree in enrolled repo"),
        (full, SessionCreate(worktreeId: records.wt.id, agent: "claude"), true, "starts session in enrolled repo"),
        (full, UIOpen(uri: "session:" + clientSession.id), true, "opens session tab in enrolled repo"),
        (full, SessionSend(id: clientSession.id, text: "run tests"), true, "sends to a session it started"),
        (full, SessionSend(id: clientChild.id, text: "status"), true, "sends to a child of a session it started"),
        (full, SessionKill(id: clientSession.id), true, "stops a session it started"),
        (full, SessionRestart(id: clientSession.id), true, "restarts a session it started"),

        // Non-enrolled repo blocks
        (full, WorktreeList(repoId: otherProject.id), false, "cannot list workspaces of a non-enrolled repo"),
        (full, GitDiff(id: otherWorkspace.id), false, "cannot diff a non-enrolled repo"),
        (full, SessionRead(id: otherSession.id), false, "cannot read a session in a non-enrolled repo"),
        (full, WorktreeCreate(repoId: otherProject.id, branch: "x"), false, "cannot create worktree in another repo"),
        (full, SessionCreate(worktreeId: otherWorkspace.id, agent: "claude"), false, "cannot launch in another repo"),
        (full, SessionCreate(cwd: "/tmp/outside-any-repo", command: "cat"), false, "cannot launch outside repos"),
        (full, UIOpen(uri: "session:" + otherSession.id), false, "cannot open tab for a non-enrolled repo"),

        // Unrelated user session & non-session UI blocks
        (full, SessionSend(id: userSession.id, text: "hi"), false, "cannot send to an unrelated user session"),
        (full, SessionWrite(id: userSession.id, text: "hi\r"), false, "cannot write to an unrelated user session"),
        (full, SessionKill(id: userSession.id), false, "cannot kill an unrelated user session"),
        (
            full, SessionCreate(worktreeId: records.wt.id, command: "cat", parent: userSession.id), false,
            "cannot attach a child session to an unrelated user session"
        ),
        (full, UIOpen(uri: "https://example.com", worktreeId: records.wt.id), false, "cannot open web URL tabs"),
        (full, UIOpen(uri: "terminal:?cmd=id", worktreeId: records.wt.id), false, "cannot open terminal URIs"),
        (full, UIOpen(uri: "file:///etc/hosts", worktreeId: records.wt.id), false, "cannot open file URIs"),

        // Hard-blocked forever: permission dialogs, pushes, merges, phone, client management, settings
        (full, SessionChoose(id: clientSession.id, answer: "allow"), false, "never answers permission dialogs"),
        (full, GitRemoteOp(id: records.wt.id, op: .push), false, "never pushes git"),
        (full, GitMerge(id: records.wt.id), false, "never merges git branches"),
        (full, GitHubPRMerge(worktreeId: records.wt.id), false, "never merges pull requests"),
        (full, PhonePair(), false, "never pairs phones"),
        (
            full, ClientCreate(name: "escalate", repos: [otherProject.id], capabilities: [.read]), false,
            "never creates grants"
        ),
        (full, ClientList(), false, "never lists grants"),
        (full, ClientRevoke(id: fullGrant.id), false, "never revokes grants"),
        (full, SettingsSet(key: "editor.fontSize", value: .int(14)), false, "never changes settings"),
        (
            full, SessionCreate(worktreeId: records.wt.id, agent: "claude", profile: "work"), false,
            "never picks account"
        ),
        (full, SessionCreate(worktreeId: records.wt.id, command: "cat", openURLs: true), false, "never sets openURLs"),

        // Least-privilege capability boundaries
        (readOnly, SessionCreate(worktreeId: records.wt.id, agent: "claude"), false, "read-only cannot launch"),
        (readOnly, SessionSend(id: clientSession.id, text: "hi"), false, "read-only cannot send"),
        (readOnly, UIOpen(uri: "session:" + clientSession.id), false, "read-only cannot ui.open"),
        (launchOnly, UIOpen(uri: "session:" + clientSession.id), false, "launch-only cannot ui.open"),
        (launchOnly, SessionSend(id: clientSession.id, text: "hi"), false, "launch-only cannot send"),

        // Client management is user-only
        (.user, ClientCreate(name: "ok", repos: [records.repo.id], capabilities: [.read]), true, "user creates grants"),
        (.user, ClientList(), true, "user lists grants"),
        (.user, ClientRevoke(id: fullGrant.id), true, "user revokes grants"),
        (
            .detached, ClientCreate(name: "no", repos: [records.repo.id], capabilities: [.read]), false,
            "detached cannot create"
        ),
        (
            .session(agentSession.id), ClientCreate(name: "no", repos: [records.repo.id], capabilities: [.read]), false,
            "agent cannot create"
        ),
        (
            typed, ClientCreate(name: "no", repos: [records.repo.id], capabilities: [.read]), false,
            "typed agent cannot create"
        ),

        // client.auth handshake caller restrictions
        (.detached, ClientAuth(token: "tok"), true, "detached process may authenticate"),
        (.user, ClientAuth(token: "tok"), true, "user process outside sessions may authenticate"),
        (.session(agentSession.id), ClientAuth(token: "tok"), false, "agent session cannot authenticate as client"),
        (
            .session(userSession.id), ClientAuth(token: "tok"), false,
            "active Kelp session cannot authenticate as client"
        ),
        (typed, ClientAuth(token: "tok"), false, "typed agent cannot authenticate as client"),
        (full, ClientAuth(token: "tok"), false, "authenticated client cannot re-authenticate"),
        (.kelpd, ClientAuth(token: "tok"), false, "kelpd child cannot authenticate as client"),
        (.unknown, ClientAuth(token: "tok"), false, "unknown caller cannot authenticate as client")
    ]
    try expectRows(records.d, table)
}
