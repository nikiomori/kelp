import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

private func p(_ text: String) -> String { "\u{1B}[200~" + text + "\u{1B}[201~" }

/// The user's words go in pieces Claude Code takes as typed (under four lines and 800 characters), what they pasted and
/// what goes with the message in one paste each. Nothing in them ends a paste early.
@Test(arguments: [
    ("a\nb\nc\nd", [], [p("a\n"), p("b\n"), p("c\n"), p("d")]),
    ("see\nlog 1\nlog 2\nwhy?", ["log 1\nlog 2"], [p("see\n"), p("log 1\nlog 2"), p("\n"), p("why?")]),
    ("fix\n\nIt stands for: x", ["\n\nIt stands for: x"], [p("fix"), p("\n\nIt stands for: x")]),
    ("a b", ["b", "b c", ""], [p("a "), p("b")]), ("a\u{1B}[201~\r\nb", [], [p("a[201~\n"), p("b")])
])
func theUsersWordsGoInPieces(text: String, pasted: [String], body: [String]) {
    #expect(LiveSession.body(text, pasted: pasted) == body.joined())
}

@Test func aLongLineIsCutWithNothingLost() {
    let line = String(repeating: "слово 🙂 ", count: 400), pieces = LiveSession.pieces(line)
    #expect(pieces.joined() == line && pieces.allSatisfy { $0.utf16.count < 800 })
}

/// A program takes pastes once it switched them on, in whatever reads that comes, until it switches them off. That
/// oh-my-pi asks for the mode after it did ("$p") switches nothing.
@Test(arguments: [
    (["\u{1B}[?2004h\u{1B}[?2031$p\u{1B}[?2004$p"], true), (["\u{1B}[?2004h", "\u{1B}[?2004$p"], true),
    (["\u{1B}[?20", "04h"], true), (["\u{1B}", "[?2004", "h"], true), (["\u{1B}[?2004$p"], false),
    (["\u{1B}[?2004h", "ready", "\u{1B}[?2004l\u{1B}[?2004$p"], false)
])
func aProgramSaysWhetherItTakesPastes(reads: [String], takes: Bool) {
    var state = LiveSession.State(
        record: Session(cwd: "/", command: "cat", agent: "omp"),
        manifest: AgentManifest(id: "omp", name: "oh-my-pi", command: "/bin/cat"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    for read in reads { state.notePasteMode(Data(read.utf8)) }
    #expect(state.kept.pasteMode == takes)
}

/// A message is the user's once, however the space round it changed on the way. Any other text, and one that would
/// start a command or a mode, goes in one paste.
@Test func onlyWhatTheChatToldOfIsTheUsers() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let c = w.c
    let id = try await c.call(
        SessionCreate(cwd: w.root.path, command: "printf '\\033[?2004h'; stty -echo; echo ready; cat -v")
    ).id
    #expect(try await waitFor(10) { try await c.call(SessionRead(id: id)).contains("ready") })
    let live = try #require(w.d.sessions.existing(id))
    #expect(try await waitFor(5) { live.takesPastes })
    func send(_ text: String, own: Bool) async throws {
        _ = try await c.call(SessionSend(id: id, text: text, enter: true, pasted: own ? [] : nil))
    }
    try await send("mine\nstill mine", own: true)
    try await send("mine\nstill mine", own: false)
    try await send("/mine\nstill mine", own: true)
    try await send("one line", own: true)
    #expect(
        try await waitFor(10) {
            let shown = try await c.call(SessionRead(id: id)).split(whereSeparator: \.isNewline).map(String.init)
            return shown.suffix(7) == [
                "^[[200~mine", "^[[201~^[[200~still mine^[[201~", "^[[200~mine", "still mine^[[201~",
                "^[[200~/mine", "still mine^[[201~", "^[[200~one line^[[201~"
            ]
        })
}

/// So is the first message of a chat they began with it (the empty workspace's field), and no other text a chat begins
/// with.
@Test(arguments: [true, false])
func theFirstMessageIsTheUsersToo(isOwn: Bool) async throws {
    let w = try daemon(agents: [
        AgentManifest(
            id: Session.claudeAgent, name: "Claude Code", command: "/bin/sh",
            args: ["-c", "printf '\\033[?2004h'; stty -echo; echo ready; cat -v"])
    ])
    defer { w.d.stop() }
    var create = SessionCreate(cwd: w.root.path, agent: Session.claudeAgent, prompt: "mine\nstill mine")
    create.pasted = isOwn ? [] : nil
    let id = try await w.c.call(create).id
    #expect(try await waitFor(20) { try await w.c.call(SessionRead(id: id)).contains("still mine^[[201~") })
    #expect(try await w.c.call(SessionRead(id: id)).contains("^[[201~^[[200~still mine") == isOwn)
}

/// An agent sends to the chats it started, but not in the user's name.
@Test func noAgentSaysItsWordsAreTheUsers() {
    var create = SessionCreate(cwd: "/", agent: "claude", prompt: "a\nb")
    #expect(create.fence.notForAgents == nil)
    create.pasted = []
    #expect(create.fence.notForAgents != nil)
    #expect(SessionSend(id: "s", text: "a\nb", pasted: []).fence.notForAgents != nil)
    #expect(SessionSend(id: "s", text: "a\nb").fence.notForAgents == nil && SessionNext.agents == .none)
}
