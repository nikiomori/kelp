import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What Codex does and its hooks don't tell: its turns toward a goal, and a turn that ends with no Stop.

/// A chat with a stand-in for Codex, which has the chat's file open and says nothing by itself.
private struct Chat {
    typealias Kelp = (d: Daemon, c: RPCClient, root: URL)
    let w: Kelp, codex: StandInCodex, id: String
    var live: LiveSession { get throws { try #require(w.d.sessions.existing(id)) } }
    var row: Session { get throws { try live.snapshot } }

    static func kelp() throws -> Kelp {
        try daemon(agents: [
            AgentManifest(
                id: "codex", name: "Codex", command: "/bin/bash", args: ["-c", "exec 3>>chat; " + staysUp],
                hooks: .settingsFlag("--settings"), resumeArgs: ["resume"])
        ])
    }
    /// A chat in Codex's `home`, which another one may be in too.
    init(_ w: Kelp, in home: URL = tmp()) async throws {
        let folder = tmp()
        (self.w, codex) = (w, try StandInCodex(in: home))
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("chat"), withDestinationURL: codex.chat)
        id = try await w.c.call(SessionCreate(cwd: folder.path, agent: "codex")).id
        try await isUp()
    }
    /// It has the chat's file open by now, which says whose it is, and rests: no tick looks after it.
    func isUp() async throws {
        #expect(try await waitFor { try w.d.agentUsage.conversations.chatFile(of: row, live: live) != nil })
        try live.state.withLock { $0.startedUp = true }
        #expect(try await waitFor { try live.state.withLock { $0.atRest } })
    }
    func hook(_ event: String, _ name: String, by agent: String? = nil) async throws {
        var hook = SessionHook(
            id: id, event: event, transcript: codex.chat.path, hookName: name, agentId: agent)
        hook.agentType = agent == nil ? nil : "default"
        _ = try await w.c.call(hook)
    }
    /// Codex tells its terminal how the chat on its screen stands. Kelp looks into that a moment later by itself, or
    /// the test does (`settle`).
    func reports(_ state: String, byItself: Bool = true) throws {
        let text = "\u{1B}]7501;state=\(state):app=codex\u{1B}\\", live = try live
        live.state.withLock { st in
            _ = st.readReports(text, Data(text.utf8))
            if !byItself { st.turnToldAt = nil }
            live.emit(st.sync())
        }
    }
    /// A turn begins that no hook tells of.
    func begins() throws {
        try codex.turn("task_started")
        try reports("working")
    }
}

/// A turn toward the goal begins with no prompt, and the next follows its end at once, whatever agent Codex started is
/// still at work. The row says so, with the goal as it is then, until the turn that meets it is over. Another chat of
/// the same home has a goal of its own.
@Test func codexWorksUntilItsGoalIsMet() async throws {
    let w = try Chat.kelp(), home = tmp(), chat = try await Chat(w, in: home), other = try await Chat(w, in: home)
    defer { w.d.stop() }
    try chat.codex.goal("Uploads survive")
    try other.codex.goal("Drafts survive")
    try chat.live.state.withLock { $0.expectHook(after: "/goal Uploads survive") }
    for one in [chat, other] { try one.begins() }
    #expect(try await waitFor { try [chat.row.goal, other.row.goal] == ["Uploads survive", "Drafts survive"] })
    #expect(try chat.live.state.withLock { $0.lineSentUp } == nil)   // its hooks aren't off
    try await chat.hook("subagent", "SubagentStart", by: "a")
    for one in [chat, other] {
        try await one.hook("done", "Stop")
        #expect(try one.row.status == .working && one.row.goal != nil && !one.live.isHeld)
    }
    try await chat.hook("subagent", "SubagentStop", by: "a")
    try chat.codex.goal("Uploads and drafts survive")
    #expect(try await waitFor { try chat.row.goal == "Uploads and drafts survive" })
    try chat.codex.goal("Uploads and drafts survive", "complete")
    #expect(try await waitFor { try chat.row.goal == nil })
    #expect(try chat.row.status == .working)
    try await chat.hook("done", "Stop")
    #expect(try chat.row.status == .done && chat.row.goal == nil)
    #expect(try other.row.status == .working && other.row.goal == "Drafts survive")
    try other.codex.goal("Drafts survive", "complete")   // just before its turn ends
    try await other.hook("done", "Stop")
    #expect(try other.row.status == .done && other.row.goal == nil)
}

/// A tool that starts at once tells that Codex works before Codex reports it, and any hook may come while that is
/// looked into. Neither hides what it works toward, nor leaves on the row that the turn before was stopped.
@Test(arguments: [true, false]) func aToolsHookHidesNoGoal(comesFirst: Bool) async throws {
    let w = try Chat.kelp(), chat = try await Chat(w)
    defer { w.d.stop() }
    try chat.live.state.withLock { $0.stoppedByUser() }
    try chat.codex.goal("Uploads survive")
    try chat.codex.turn("task_started")
    if !comesFirst { try chat.reports("working", byItself: false) }
    try await chat.hook("command", "PreToolUse")
    #expect(try chat.row.status == .working && chat.row.goal == nil && chat.row.summary.isEmpty)
    if comesFirst {
        try chat.reports("working")
    } else {
        try chat.live.settle(by: chat.codex.chat, heard: .distantFuture)
    }
    #expect(try await waitFor { try chat.row.goal == "Uploads survive" })
}

/// A chat closed with its goal open goes on with it when it is opened again. One that was met before, or paused, stays
/// what it is, and the next turn ends with its Stop. The chat shows the goal as Codex keeps it.
@Test(arguments: ["active", "complete", "paused"]) func aChatOpenedAgainKeepsItsGoal(status: String) async throws {
    let w = try Chat.kelp(), chat = try await Chat(w), goesOn = status == "active"
    defer { w.d.stop() }
    try chat.codex.goal("Uploads survive", status, seconds: 90)
    try chat.codex.turn("task_complete")
    w.d.sessions.pauseOne(chat.id)
    _ = try w.d.sessions.wake(chat.id)
    try await chat.isUp()
    if goesOn {
        try chat.begins()
        #expect(try await waitFor { try chat.row.status == .working && chat.row.goal == "Uploads survive" })
    } else {
        try chat.reports("idle")
        #expect(try chat.row.status != .working)
        try await chat.hook("working", "UserPromptSubmit")
        try chat.begins()
    }
    let shown = try await w.c.call(SessionConversation(id: chat.id))?.aims?.goal
    #expect(shown?.text == (status == "complete" ? nil : "Uploads survive"))
    #expect(shown?.paused == (status == "paused" ? 90 : nil))
    try await chat.hook("done", "Stop")
    #expect(try chat.row.status == (goesOn ? .working : .done) && chat.row.goal == (goesOn ? "Uploads survive" : nil))
}

/// A turn begins or ends as Codex reports when the chat's own file has that too, and no hook told more since. The
/// report may be of one of its agents, which the user looks at: then the turn goes on as it was. Of these commands,
/// only a /review begins with a prompt's hook.
@Test(arguments: [
    ("/goal", "idle", "turn_aborted", AgentStatus.idle), ("/review", "done", "task_complete", .done),
    ("/compact", "done", "task_complete", .done)
])
func aTurnOfCodexsEndsWithNoStop(command: String, report: String, written: String, status: AgentStatus) async throws {
    let w = try Chat.kelp(), chat = try await Chat(w), file = chat.codex.chat, hasGoal = command == "/goal"
    defer { w.d.stop() }
    try chat.codex.turn("task_complete")
    try chat.reports("working", byItself: false)
    try chat.live.settle(by: file)
    #expect(try chat.row.status == .idle)
    if hasGoal { try chat.codex.goal("Uploads survive") }
    try chat.codex.turn("task_started")
    try chat.live.settle(by: file, heard: .distantFuture)
    #expect(try chat.row.status == .idle && chat.row.goal == nil)
    if command == "/review" {
        try await chat.hook("working", "UserPromptSubmit")
    } else {
        try chat.live.settle(by: file)
    }
    #expect(try chat.row.status == .working && chat.row.goal == (hasGoal ? "Uploads survive" : nil))
    try chat.reports(report, byItself: false)
    try chat.live.settle(by: file)
    #expect(try chat.row.status == .working)
    try chat.reports("working")
    if hasGoal { try chat.codex.goal("Uploads survive", "paused") }
    try chat.codex.turn(written)
    try chat.reports(report)
    #expect(try await waitFor { try chat.row.status == status })
    #expect(try chat.row.summary == (status == .idle ? "Stopped by you" : "") && chat.row.goal == nil)
}

/// Codex reports that it is done while an agent that it started works on. What holds the row outlasts that.
@Test func aHeldTurnOfCodexsOutlastsItsReport() async throws {
    let w = try Chat.kelp(), chat = try await Chat(w)
    defer { w.d.stop() }
    try await chat.hook("working", "UserPromptSubmit")
    try chat.begins()
    try await chat.hook("subagent", "SubagentStart", by: "a")
    try await chat.hook("done", "Stop")
    try chat.codex.turn("task_complete")
    try chat.reports("done", byItself: false)
    try chat.live.settle(by: chat.codex.chat)
    #expect(try chat.row.status == .working && chat.live.isHeld)
}

/// Once the plan's limit has reset, a goal that it stopped goes on with Codex's own command for that. Codex would
/// answer a "continue", and leave the goal where it is.
@Test(arguments: [("usage_limited", "/goal resume"), ("paused", "continue")])
func whatTheLimitStoppedGoesOn(status: String, typed: String) async throws {
    let w = try Chat.kelp(), chat = try await Chat(w)
    defer { w.d.stop() }
    try chat.codex.goal("Uploads survive", status)
    try await chat.hook("working", "UserPromptSubmit")
    try chat.live.hitLimit(.init(kind: "usage", percent: 100, resets: nil))
    try chat.live.overrideStatus(.error)
    #expect(try chat.row.status == .error && chat.row.limitHit != nil)
    _ = try await w.c.call(SessionContinueAt(id: chat.id, at: Date()))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: chat.id)).contains(typed) })
}

/// The window reads a chat again when its goal changed. The chat's file doesn't say that it got stuck.
@Test func aChatIsReadAgainWhenItsGoalChanged() throws {
    let codex = try StandInCodex(), before = ChatFile.version(of: codex.chat)
    try codex.goal("Uploads survive", "blocked")
    #expect(ChatFile.version(of: codex.chat) != before)
}

/// A stand-in for a Codex that opens a chat again whose goal was stopped. As it says that it rests it asks about that,
/// in a box over the conversation, whose words go on at both sides, and its field stays under it. Return takes the
/// answer the cursor is on, and letters do nothing there.
private let goalAsked = #"""
    use utf8; binmode(STDOUT, ':utf8'); $| = 1; system('stty raw -echo');
    my ($asks, $down, $field, $heard) = (0, 0, '', '');
    sub draw {
        print "\e[2J\e[H$heard\e[12;1H› ", $field eq '' ? 'Ask Codex to do anything' : $field;
        return if !$asks;
        my ($y, $up, $low) = (1, $down ? (' ', '›') : ('›', ' '));
        printf "\e[%d;1H  th%-72sof", ++$y, $_ for '', '  Resume paused goal?', '  Goal: Uploads survive', '', '',
            "$up 1. Resume goal   Mark it active and continue when idle",
            "$low 2. Leave paused  Keep it paused; use /goal resume later", '', '  enter select · esc back';
    }
    print "\e[?2004h"; draw; select(undef, undef, undef, 0.3);
    print "\e]7501;state=idle:app=codex\e\\"; $asks = 1; draw;
    while (sysread(STDIN, my $key, 1)) {
        if ($key eq "\e") {
            $key .= $_ while $key !~ /[A-Za-z~]$/ && sysread(STDIN, $_, 1);
            $down = $key eq "\e[B" if $key =~ /[AB]$/;
        } elsif ($key eq "\r") {
            $heard .= $asks ? ($down ? 'left;' : 'resumed;') : "heard $field;"; ($asks, $field) = (0, '');
        } elsif (!$asks) { $field .= $key }
        draw;
    }
    """#

/// It is asked before anything is said there, with Codex's own answers, neither of which is marked. What was sent waits
/// for one of them, and goes in then.
@Test(arguments: [("Resume goal", "resumed"), ("Leave paused", "left")])
func aGoalThatRestsIsAskedAboutFirst(answer: String, taken: String) async throws {
    let a = try await Asked(
        AgentManifest(
            id: "codex", name: "Codex", command: "/usr/bin/perl", args: ["-e", goalAsked, "--"],
            hooks: .settingsFlag("--settings")))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Count the jobs"))
    #expect(try await waitFor(20) { try await a.row()?.status == .waiting })
    let row = try #require(try await a.row())
    #expect(row.summary == "Resume paused goal?" && row.asksNote == "Goal: Uploads survive")
    #expect(row.choices == ["Resume goal", "Leave paused"] && row.choiceAt == -1)
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: answer, question: row.summary)))
    #expect(
        try await waitFor(20) {
            try await a.w.c.call(SessionRead(id: a.id, screen: true)).contains("\(taken);heard Count the jobs;")
        })
}
