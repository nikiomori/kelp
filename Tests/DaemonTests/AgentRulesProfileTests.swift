import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// The agent rules' table (`whoMayDoWhat`), for how a session starts: under the agent's own account, not the user's
// others, and with no page that opens by itself as the user.

/// An agent starts a child, restarts or hands off under its own account (`profile`), never another of the user's
/// (`accounts.*`): those are the user's to pick, in Kelp's window or a terminal of theirs.
@Test func anAgentStartsSessionsUnderItsOwnAccount() throws {
    let r = try RuleRecords(), wt = r.wt
    defer { r.d.stop() }
    let mine = try r.session {
        $0.agent = "claude"
        $0.profile = "work"
    }
    let kid = try r.session {
        $0.agent = "claude"
        $0.parent = mine.id
    }
    let own = Caller.session(mine.id)
    func withEnv(_ env: [String: String]) -> SessionCreate {
        var create = SessionCreate(worktreeId: wt.id, agent: "claude", parent: mine.id)
        create.env = env
        return create
    }
    try expectRows(
        r.d,
        [
            (own, SessionCreate(worktreeId: wt.id, agent: "claude", parent: mine.id), true, "a child, as it is"),
            (
                own, SessionCreate(worktreeId: wt.id, agent: "claude", profile: "work", parent: mine.id), true,
                "under its own account"
            ),
            (
                own, SessionCreate(worktreeId: wt.id, agent: "claude", profile: "personal", parent: mine.id), false,
                "not under another of the user's"
            ),
            (own, SessionRestart(id: kid.id, profile: "personal"), false, "nor moves its child to one"),
            (own, withEnv(["CLAUDE_CONFIG_DIR": "/Users/x/.claude-personal"]), false, "nor names one's folder"),
            (own, withEnv(["OPENAI_BASE_URL": "http://localhost:8080"]), true, "other variables it sets"),
            (.detached, SessionCreate(cwd: "/tmp", command: "cat"), true, "from nowhere, a terminal"),
            (
                .detached, SessionCreate(cwd: "/tmp", command: "cat", profile: "work"), false,
                "under no account of its own"
            ),
            (.user, SessionCreate(worktreeId: wt.id, agent: "claude", profile: "personal"), true, "the user picks any")
        ])
}

/// A session started with `openURLs` has the first local page it prints open by itself, as a plain page tab logged in
/// as the user (a run's dev server, a notebook's Jupyter): not an agent's to ask for, by any method that starts one.
/// What it serves, it opens with cookies of its own (`kelp browser open`).
@Test func anAgentsSessionsOpenNoPageByThemselves() throws {
    let r = try RuleRecords(), wt = r.wt
    defer { r.d.stop() }
    let mine = try r.session { $0.agent = "claude" }
    let kid = try r.session {
        $0.agent = "claude"
        $0.parent = mine.id
    }
    let own = Caller.session(mine.id)
    try expectRows(
        r.d,
        [
            (
                own, SessionCreate(worktreeId: wt.id, command: "npm run dev", openURLs: true, parent: mine.id), false,
                "a command it starts doesn't open its page as the user"
            ),
            (
                own, SessionCreate(worktreeId: wt.id, command: "npm run dev", openURLs: false, parent: mine.id), true,
                "said as off, it starts"
            ),
            (own, SessionRestart(id: kid.id, openURLs: true), false, "nor a child it restarts"),
            (own, SessionRestart(id: kid.id, runAgain: true), false, "and Run Again is the user's click alone"),
            (own, SessionHandoff(id: kid.id, openURLs: true), false, "or hands off"),
            (.detached, SessionCreate(cwd: "/tmp", command: "cat", openURLs: true), false, "from nowhere, the same"),
            (
                .user, SessionCreate(worktreeId: wt.id, command: "jupyter lab", openURLs: true), true,
                "the user's own does (a notebook's Jupyter)"
            )
        ])
}
