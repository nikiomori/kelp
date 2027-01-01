import Core
import CorePhone
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// The agent rules' table (`whoMayDoWhat`), for a background client (`Caller.client`): an agent with no session, whom the
// user let into some projects.

private struct Let {
    let r: RuleRecords, bot: Caller
    /// A session the client started, one that session started, the user's agent in the project, and one in a project the
    /// client wasn't let into.
    let mine: Session, child: Session, theirs: Session, away: Session
    /// The user's idle workspace in the project, one the client made there, and one in the other project.
    let idle: Worktree, made: Worktree, outside: Worktree

    init() throws {
        r = try RuleRecords()
        let store = r.d.sessions.store, other = Repo(name: "other", path: "/tmp/other-\(UUID().uuidString)")
        bot = .client(ClientGrant(id: "bot", name: "bot", repos: [r.repo.id]))
        outside = Worktree(repoId: other.id, branch: "main", path: other.path)
        idle = Worktree(repoId: r.repo.id, branch: "idle", path: "/tmp/idle")
        var made = Worktree(repoId: r.repo.id, branch: "bot", path: "/tmp/bot")
        made.madeBy = bot.origin
        self.made = made
        away = Session(worktreeId: outside.id, cwd: outside.path, command: "claude", argv: ["claude"])
        try store.save(other)
        for workspace in [outside, idle, made] { try store.save(workspace) }
        try store.save(away)
        mine = try r.session { [bot] in
            $0.origin = bot.origin
            $0.worktreeId = made.id
        }
        child = try r.session { [mine] in
            $0.parent = mine.id
            $0.worktreeId = made.id
        }
        theirs = try r.session { $0.agent = "claude" }
    }
}

@Test func aBackgroundClientStartsAndReadsOnlyWhereItWasLetIn() throws {
    let l = try Let(), bot = l.bot, wt = l.r.wt, repo = l.r.repo
    defer { l.r.d.stop() }
    try expectRows(
        l.r.d,
        [
            (bot, SessionCreate(worktreeId: wt.id, agent: "claude"), true, "an agent in its project"),
            (bot, SessionCreate(cwd: wt.path, command: "cat"), true, "by its folder"),
            (bot, WorktreeCreate(repoId: repo.id, branch: "x"), true, "a workspace there"),
            (bot, WorkspaceCreate(repoId: repo.id), true, "or a group's"),
            (bot, SessionRead(id: l.theirs.id), true, "reads the user's session there"),
            (bot, UIOpen(uri: "session:" + l.theirs.id), true, "shows it"),
            (bot, UIOpen(uri: "session:" + l.theirs.id, worktreeId: wt.id), true, "in its workspace"),
            (bot, SessionCreate(worktreeId: l.outside.id, agent: "claude"), false, "not in another project"),
            (bot, SessionCreate(cwd: l.outside.path, command: "cat"), false, "nor by its folder"),
            (bot, WorktreeCreate(repoId: l.outside.repoId, branch: "x"), false, "no workspace there"),
            (bot, SessionRead(id: l.away.id), false, "reads no session there"),
            (bot, UIOpen(uri: "session:" + l.away.id), false, "nor shows one"),
            (bot, RepoList(), true, "the lists, as any agent"),
            (bot, SessionList(), true, "of every project"),
            (bot, GitDiff(id: l.outside.id), true, "and a diff"),
            (.detached, SessionCreate(worktreeId: wt.id, agent: "claude"), false, "not signed in, it starts nothing"),
            (.detached, SessionRead(id: l.theirs.id), false, "and reads no session")
        ])
}

@Test func aBackgroundClientActsOnlyOnWhatItStarted() throws {
    let l = try Let(), bot = l.bot
    defer { l.r.d.stop() }
    try expectRows(
        l.r.d,
        [
            (bot, SessionSend(id: l.mine.id, text: "hi"), true, "its session"),
            (bot, SessionSend(id: l.child.id, text: "hi"), true, "one that session started"),
            (bot, SessionRestart(id: l.mine.id), true, "restarts it"),
            (bot, SessionKill(id: l.mine.id), true, "stops it"),
            (bot, SessionCreate(worktreeId: l.r.wt.id, agent: "claude", parent: l.mine.id), true, "a child of it"),
            (bot, WorktreeArchive(id: l.made.id), true, "the workspace it made"),
            (bot, SessionSend(id: l.theirs.id, text: "hi"), false, "not the user's agent"),
            (bot, SessionWrite(id: l.theirs.id, text: "hi\r"), false, "by no method"),
            (bot, SessionKill(id: l.theirs.id), false, "nor stops it"),
            (bot, SessionCreate(worktreeId: l.r.wt.id, agent: "claude", parent: l.theirs.id), false, "nor as a parent"),
            (bot, WorktreeArchive(id: l.idle.id), false, "nor a workspace of the user's, idle or not"),
            (bot, UIBrowser(action: .info, worktreeId: l.idle.id), false, "nor its pages"),
            (bot, UIOpen(uri: "diff:" + l.idle.id), false, "nor its tabs"),
            (
                .client(ClientGrant(id: "other", name: "other", repos: [l.r.repo.id])),
                SessionSend(id: l.mine.id, text: "hi"), false, "nor another client's"
            )
        ])
}

/// What no agent may do, no client may: both are held to the one set of rules.
@Test func aBackgroundClientIsHeldToEveryAgentRule() throws {
    let l = try Let(), bot = l.bot, wt = l.r.wt
    defer { l.r.d.stop() }
    var account = SessionCreate(worktreeId: wt.id, agent: "claude")
    account.env = ["CLAUDE_CONFIG_DIR": "/Users/x/.claude-personal"]
    try expectRows(
        l.r.d,
        [
            (bot, account, false, "another account of the user's, by its folder"),
            (bot, SessionCreate(worktreeId: wt.id, agent: "claude", profile: "work"), false, "or by its name"),
            (bot, SessionRestart(id: l.mine.id, runAgain: true), false, "Run Again is the user's click"),
            (bot, SessionCreate(worktreeId: wt.id, command: "cat", openURLs: true), false, "no page as the user"),
            (bot, SessionCreate(worktreeId: wt.id, command: "cat", tmux: "main"), false, "no tmux of the user's"),
            (bot, SessionChoose(id: l.mine.id, answer: "allow"), false, "answers no question"),
            (bot, SessionHook(id: l.mine.id, event: "stop"), false, "reports for no session"),
            (bot, UIOpen(uri: "https://example.com", worktreeId: wt.id), false, "opens no page as the user"),
            (bot, GitRemoteOp(id: l.made.id, op: .push), false, "pushes nothing"),
            (bot, GitMerge(id: l.made.id), false, "merges nothing"),
            (bot, GitHubPRMerge(worktreeId: l.made.id), false, "no pull request"),
            (bot, PhonePair(), false, "pairs no phone"),
            (bot, ClientCreate(name: "more", repos: [l.outside.repoId]), false, "lets nobody in"),
            (bot, ClientList(), false, "sees no other client"),
            (bot, ClientRevoke(id: "bot"), false, "takes no token back")
        ])
}

@Test func onlyAProgramOutsideEverySessionSignsInAsAClient() throws {
    let l = try Let(), signIn = ClientAuth(token: "t")
    defer { l.r.d.stop() }
    try expectRows(
        l.r.d,
        [
            (.detached, signIn, true, "a launchd job"),
            (.user, signIn, true, "a script the user tries in their terminal"),
            (.session(l.theirs.id), signIn, false, "an agent"),
            (.session(l.r.term.id), signIn, false, "a program in a terminal of Kelp's"),
            (.typedAgent(l.r.term.id), signIn, false, "an agent typed there"),
            (.kelpd, signIn, false, "an extension's command"),
            (.unknown, signIn, false, "one Kelp can't tell"),
            (l.bot, signIn, false, "one signed in already"),
            (.detached, ClientCreate(name: "me", repos: [l.r.repo.id]), false, "and none lets itself in"),
            (.session(l.theirs.id), ClientCreate(name: "me", repos: [l.r.repo.id]), false, "nor does an agent"),
            (.user, ClientCreate(name: "bot", repos: [l.r.repo.id]), true, "only the user")
        ])
}
