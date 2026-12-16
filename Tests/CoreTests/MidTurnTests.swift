import Core
import Testing

/// Only an agent at work is in the middle of a turn: closing its tab stops the turn. A terminal or a plain command at
/// work, and an agent that's ready, asks or is paused, lose nothing.
@Test(arguments: [
    ("claude", AgentStatus.working, true),
    ("codex", .working, true),
    ("claude", .idle, false),
    ("claude", .waiting, false),
    ("claude", .paused, false),
    (Session.shellAgent, .working, false),
    (Session.customAgent, .working, false)
])
func onlyAWorkingAgentIsMidTurn(agent: String, status: AgentStatus, midTurn: Bool) {
    #expect(Session(cwd: "/", command: agent, agent: agent, status: status).isMidTurn == midTurn)
}
