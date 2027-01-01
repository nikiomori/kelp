import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What an agent asks before it does what a command of the user's says ("/goal drop"). No agent tells of it.

/// A stand-in for an agent with "❯" before its field. A line sent there is `heard`. "Work" begins a turn, and ⌃T, ⌃W
/// and ⌃E make it say that the turn is over, goes on or failed. "/drop" asks with its answers, "/side" has them side by
/// side, and "/list" is a list, each a moment after its command. Return takes what is marked there, and Esc closes it.
/// Its keys are written down: "E" for Esc, "R" for Return.
private func agent(_ id: String = "omp", hooked: Bool = false) async throws -> (Asked, LiveSession) {
    let script = #"""
        use IO::Select; $| = 1; system('stty raw -echo');
        my ($in, $at, $field, $down, $rows) = (IO::Select->new(\*STDIN), '', '', 0, 0);
        my %says = ("\x14" => 'done', "\x17" => 'working', "\x05" => 'error');
        sub says { print "\e]7501;state=$_[0]:app=omp\a" }
        sub press { open(my $f, '>>', $ENV{KEYS}); print $f $_[0]; close $f }
        sub draw {
            my ($up, $low) = $down ? (' ', '❯') : ('❯', ' '); print "\e[12;1H\e[J";
            if ($at eq '/drop') {
                print "╭─ Drop it? ───────╮\r\n│ It goes.         │\r\n│                  │\r\n│  $up Yes           │\r\n"
                    . "│  $low No            │\r\n│ ↑/↓ navigate     │\r\n╰──────────────────╯"
            } elsif ($at eq '/side') { print "   Drop it?        esc\r\n\r\n       Cancel  Confirm" }
            elsif ($at eq '/list') { print "  Things\r\n\r\n  $up This\r\n  $low That\r\n\r\n  esc to close" }
            else { print "❯ $field" }
        }
        sub note { $rows++; print "\e[", 1 + $rows, ";1H$_[0];"; ($at, $down) = ('', 0); draw }
        says('idle'); print "\e[?2004h\e[1;1Homp"; draw;
        while (sysread(STDIN, my $key, 1)) {
            if ($says{$key}) { says($says{$key}); next }
            if ($key eq "\e" && $in->can_read(0.1)) {
                my $all = ''; $all .= $key while $all !~ /^\[[AB]|\e\[201~$/ && sysread(STDIN, $key, 1);
                if ($all =~ /^\[([AB])/) { $down = $1 eq 'B'; draw; next }
                if ($at eq '') { $field .= $all =~ s/^\[200~|\e\[201~$//gr; draw }
            } elsif ($key eq "\e") {
                press('E'); note('said nothing') if $at ne '';
            } elsif ($key eq "\r") {
                press('R');
                if ($at ne '') { note('said ' . ($down ? 'No' : 'Yes')); next }
                my $line = $field; $field = '';
                if ($line =~ m{^(/\w+)}) { draw; select(undef, undef, undef, 0.4); $at = $1; draw; next }
                says('working'); note("heard $line"); says('done') if $line ne 'Work';
            } elsif ($at eq '') {
                if ($key eq "\x7f") { chop $field } else { $field .= $key }
                draw;
            }
        }
        """#
    let a = try await Asked(
        AgentManifest(
            id: id, name: "Agent", command: "/usr/bin/perl", args: ["-e", script],
            env: ["KEYS": tmp().path + "-keys"], quietSeconds: 1,
            hooks: hooked ? .settingsFile(env: "KELP_TEST_HOOKS", replaces: nil) : nil))
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(30) { live.startedUp && live.takesPastes })
    // More than one message when the Mac is too busy for its field to be seen with the first.
    func isKnown() -> Bool { live.state.withLock { $0.dialog.mark } != nil }
    for turn in 1...6 where !isKnown() {
        try await a.send("Hello there")
        #expect(try await waitFor(20) { try await a.heard().count == turn && live.snapshot.status == .done })
    }
    try #require(isKnown())
    return (a, live)
}
private let next = "Thanks"
private let answers = ["Yes", "No"]
extension Asked {
    fileprivate func send(_ text: String) async throws { _ = try await w.c.call(SessionSend(id: id, text: text)) }
    fileprivate func shows(_ text: String) async throws -> Bool {
        try await w.c.call(SessionRead(id: id, screen: true)).contains(text)
    }
    /// The lines it got, in their order.
    fileprivate func heard() async throws -> [String] {
        try await w.c.call(SessionRead(id: id, screen: true)).matches(of: /heard ([^;]*);/).map { String($0.1) }
    }
    fileprivate func works() async throws {
        try await send("Work")
        #expect(try await waitFor(10) { try await heard().last == "Work" })
        #expect(try await waitFor(10) { try await row()?.status == .working })
    }
    fileprivate func answer(_ answer: String) async throws {
        #expect(try await w.c.call(SessionChoose(id: id, answer: answer, question: "Drop it?")))
        #expect(try await waitFor(10) { try await shows("said \(answer);") })
    }
    fileprivate var escapes: Int { pressed?.filter { $0 == "E" }.count ?? 0 }
}

/// It is asked with its answers, none of which is marked, at rest and over a turn. A message waits until it is answered
/// and goes in then, once, also one sent with Send Now. Over a turn it waits for the end of that too. Asked for in the
/// terminal, it is told only once something is sent. A message may be sent before it is there.
@Test(
    arguments: [
        (false, "in the chat", "Yes"), (true, "in the chat", "No"), (false, "in the terminal", "No"),
        (true, "in the terminal", "Yes"), (false, "at once", "No"), (true, "at once", "Yes")
    ])
func whatACommandMakesAnAgentAskIsTheUsersToAnswer(atWork: Bool, how: String, answer: String) async throws {
    let (a, live) = try await agent(), inTerminal = how == "in the terminal"
    defer { a.w.d.stop() }
    if atWork { try await a.works() }
    if inTerminal { live.userInput(Data("/drop it\r".utf8)) } else { try await a.send("/drop it") }
    if how != "at once" {
        #expect(try await waitFor(10) { try await a.shows("Drop it?") })
        for _ in 0..<3 where inTerminal { _ = live.tick() }
        let told = inTerminal ? (atWork ? .working : .done) : AgentStatus.waiting
        #expect(try await waitFor(10) { live.snapshot.status == told })
    }
    try await a.send(next)
    #expect(try await waitFor(20) { live.snapshot.status == .waiting && live.snapshot.next == [next] })
    let row = live.snapshot
    #expect(row.summary == "Drop it?" && row.choices == answers && row.asksNote == "It goes." && row.choiceAt == -1)
    #expect(try await a.w.c.call(SessionNext(id: a.id, take: next)))
    try await a.send(next)   // Send Now
    #expect(try await waitFor(10) { live.snapshot.next == [next] })
    #expect(try await !a.shows("said"))
    try await a.answer(answer)
    if atWork {
        #expect(try await waitFor(10) { live.state.withLock { $0.dialog.answered == nil } })
        _ = live.tick()   // what waited for the answer alone goes in now
        #expect(live.snapshot.status == .working && live.snapshot.next == [next])
        live.pty.write(Data([0x14]))
    }
    #expect(try await waitFor(20) { try await a.heard().last == next && live.snapshot.next == nil })
    #expect(try await a.heard().count { $0 == next } == 1 && a.escapes == 0)
}

/// A "No" to it isn't one to a permission, which would end Grok's turn and hold what waits.
@Test func aNoToWhatACommandMakesGrokAskEndsNoTurn() async throws {
    let (a, live) = try await agent("grok")
    defer { a.w.d.stop() }
    try await a.works()
    try await a.send("/drop it")
    #expect(try await waitFor(10) { live.snapshot.status == .waiting })
    try await a.send(next)
    #expect(try await waitFor(10) { live.snapshot.next == [next] })
    try await a.answer("No")
    live.pty.write(Data([0x14]))
    #expect(try await waitFor(20) { try await a.heard().last == next && live.snapshot.nextHeld == nil })
}

/// The turn beneath it may end, fail or go on, as a goal's does. The row asks on, and says that after the answer.
@Test(arguments: [([0x14], .done), ([0x14, 0x17], .working), ([0x05], .error)] as [([UInt8], AgentStatus)])
func theTurnGoesOnBeneathTheQuestion(says: [UInt8], after: AgentStatus) async throws {
    let (a, live) = try await agent()
    defer { a.w.d.stop() }
    try await a.works()
    try await a.send("/drop it")
    #expect(try await waitFor(10) { live.snapshot.status == .waiting })
    let id = live.state.withLock(\.menuID)
    for (index, key) in says.enumerated() {
        live.pty.write(Data([key]))
        let status = index == says.count - 1 ? after : .done
        #expect(try await waitFor(10) { live.state.withLock(\.dialog.before) == status })
    }
    #expect(live.snapshot.status == .waiting && live.snapshot.choices == answers)
    #expect(live.state.withLock(\.menuID) == id)   // the same card all along
    try await a.answer("No")
    #expect(try await waitFor(10) { live.snapshot.status == after })
}

/// An agent with hooks tells the end of its turn with one, and the question is told again.
@Test func aHookOfTheTurnLeavesTheQuestion() async throws {
    let (a, live) = try await agent(hooked: true)
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionHook(id: a.id, event: "working"))
    try await a.send("/drop it")
    #expect(try await waitFor(10) { live.snapshot.status == .waiting })
    _ = try await a.w.c.call(SessionHook(id: a.id, event: "done"))
    try await a.send(next)
    #expect(try await waitFor(20) { live.snapshot.status == .waiting && live.snapshot.next == [next] })
    #expect(live.snapshot.choices == answers && a.escapes == 0)
    try await a.answer("No")
    #expect(try await waitFor(20) { try await a.heard().last == next })
}

/// Stop closes it with one Esc, which doesn't reach the turn. Keys typed there end it once its screen says so.
@Test(arguments: [true, false]) func theQuestionEndsAsItsScreenSays(byStop: Bool) async throws {
    let (a, live) = try await agent()
    defer { a.w.d.stop() }
    if byStop { try await a.works() }
    try await a.send("/drop it")
    #expect(try await waitFor(10) { live.snapshot.status == .waiting })
    if byStop {
        _ = try await a.w.c.call(SessionStop(id: a.id))
    } else {
        for key in ["\u{1B}[B", "\r"] { live.userInput(Data(key.utf8)) }
    }
    #expect(try await waitFor(10) { try await a.shows(byStop ? "said nothing;" : "said No;") })
    #expect(try await waitFor(10) { live.snapshot.status == (byStop ? .working : .done) })
    #expect(a.escapes == (byStop ? 1 : 0) && live.snapshot.choices == nil)
}

/// Words that a client gives as its answer are a message too, and the chat keeps its turns and says that they wait.
@Test func wordsDontAnswerWhatACommandAsks() async throws {
    let (a, live) = try await agent("claude")
    defer { a.w.d.stop() }
    let file = tmp().appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    let at = ISO8601DateFormatter().string(from: Date() + 3600)
    try Data(#"{"type":"user","timestamp":"\#(at)","message":{"content":"Hi"}}\#n"#.utf8).write(to: file)
    _ = try await a.w.c.call(SessionHook(id: a.id, event: "done", transcript: file.path))
    try await a.send("/drop it")
    #expect(try await waitFor(10) { live.snapshot.status == .waiting })
    let chat = try await a.w.c.call(SessionConversation(id: a.id))
    #expect(chat?.asksFirst == true && chat?.turns.map(\.text) == ["Hi"])
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: ["Drop it?": [next]])))
    #expect(try await waitFor(10) { live.snapshot.next == [next] })
    #expect(try await !a.shows("said"))
    try await a.answer("Yes")
    #expect(try await waitFor(20) { try await a.heard().last == next })
    #expect(try await a.w.c.call(SessionConversation(id: a.id))?.asksFirst == nil)
}

/// The kelpd that takes the chat over amid the question asks it on, as the one before did.
@Test func theNextKelpdAsksItToo() async throws {
    let (a, _) = try await agent()
    defer { a.w.d.stop() }
    try await a.send("/drop it")
    #expect(try await waitFor(10) { try await a.row()?.status == .waiting })
    let after = try Daemon(root: a.w.root)
    try after.start(adopting: try #require(a.w.d.handOver()) as Handover)
    defer { after.stop() }
    let c = try client(a.w.root), live = try #require(after.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.state.withLock(\.dialog.menu) != nil })
    #expect(live.snapshot.choices == answers && live.snapshot.choiceAt == -1)
    #expect(try await c.call(SessionAnswer(id: a.id, answers: ["Drop it?": [next]])))
    #expect(try await waitFor(10) { live.snapshot.next == [next] })
    #expect(try await c.call(SessionChoose(id: a.id, answer: "No", question: "Drop it?")))
    func shown() async throws -> String { try await c.call(SessionRead(id: a.id, screen: true)) }
    #expect(try await waitFor(20) { try await shown().contains("heard \(next);") })
    #expect(try await shown().contains("said No;") && a.escapes == 0)
}

/// What can't be read with its answers is told by its command: a question at once, and a list that the user opened over
/// a turn once a message waits for it, which gets no Esc. Then the user closes it, and the message goes in.
@Test(arguments: [("/side", false), ("/side", true), ("/list", true)])
func whatOnlyTheTerminalAnswersIsToldByItsCommand(command: String, atWork: Bool) async throws {
    let (a, live) = try await agent()
    defer { a.w.d.stop() }
    if atWork { try await a.works() }
    if command == "/side" { try await a.send(command) } else { live.userInput(Data("\(command)\r".utf8)) }
    #expect(try await waitFor(10) { try await a.shows(command == "/side" ? "Confirm" : "Things") })
    if command == "/side" { #expect(try await waitFor(10) { live.snapshot.status == .waiting }) }
    try await a.send(next)
    #expect(try await waitFor(20) { live.snapshot.status == .waiting && live.snapshot.next == [next] })
    #expect(live.snapshot.summary == command && live.snapshot.choices == nil && a.escapes == 0)
    live.userInput(Data([0x1B]))
    if atWork, command == "/side" {
        #expect(try await waitFor(10) { live.snapshot.status == .working })
        live.pty.write(Data([0x14]))
    }
    #expect(try await waitFor(20) { try await a.heard().last == next && live.snapshot.next == nil })
    #expect(a.escapes == 1)
}
