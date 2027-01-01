import Core
import Foundation
import TestSupport
import Testing

@testable import Agents
@testable import Daemon
@testable import DaemonTestKit

// What an agent is told while it asks something: a permission that opens as the words come must not be given by them.

/// A chat whose agent asks `asks` as the first key of a message comes, or, with a `leftover`, once its words are in the
/// field ("at its Enter": as that comes, which it takes), and `RAN` stands on its screen once a "y", a "1" or Return
/// went there. `keeps`: its field stays beside the question and takes the words; else it is away meanwhile, with what is
/// in it, unless that "is dropped". A line sent is `heard`, and a Delete is `DEL`. The question is over once the file
/// `over` is there, with what the agent says of that. With a `leftover` "as its turn failed", the first line sent is.
/// Crush and Grok say themselves what they do, and Grok reads the message a second late.
private struct Asking {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, live: LiveSession, told: URL, over: URL

    init(_ agent: String, asks: String, keeps: Bool = false, leftover: String = "") async throws {
        let script = #"""
            use IO::Select; $| = 1; system('stty raw -echo');
            my ($start, $told, $over, $ask, $keeps, $left, $late) = @ARGV;
            my ($in, $asks, $field, $got, $fails) = (IO::Select->new(\*STDIN), 0, '', '', $left =~ /failed/);
            sub field { print "\e[6;1H\e[K\xE2\x80\xBA $field\e[?25h\e[?2026l" }
            sub ask {
                $asks = 1; print $keeps ? '' : "\e[6;1H\e[K", "\e[2;1H$ask\e[?2026l";
                select(undef, undef, undef, 0.02) until -e $told;
            }
            print "\e[?2004hready$start"; field;
            while (1) {
                $field = '' if $asks && $left =~ /dropped/;
                if ($asks && -e $over) { $asks = 0; open(my $f, '<', $over); print "\e[2;1H\e[J", <$f>; field }
                ask if $left && $left !~ /Enter/ && length $field && !$asks && !-e $over;
                $in->can_read(0.05) or next; select(undef, undef, undef, $late); $late = 0;
                sysread(STDIN, my $key, 1) or last;
                ask if !$left && !$asks && !-e $over;
                $got = '' if $got eq "\e" && $key eq "\e"; $got .= $key;
                if ($got =~ /^\e/) { $got =~ /^\e\[200~(.*)\e\[201~$/s or next; $field .= $1 if !$asks || $keeps }
                elsif ($asks && !($keeps && length $field)) { print "\e[10;1HRAN" if $key =~ /[y1\r]/ }
                elsif ($key eq "\x7f") { chop $field; print "\e[14;1HDEL" }
                elsif ($key eq "\r" && $left =~ /Enter/ && !-e $over) { ask }
                elsif ($key eq "\r" && $fails) { print "\e[12;1Hheard $field;\#(says("error"))"; $fails = 0 }
                elsif ($key eq "\r") { print "\e[12;1Hheard $field;"; $field = '' }
                else { $field .= $key }
                $got = ''; field if !$asks || $keeps;
            }
            """#
        let folder = tmp(), saysItself = ["crush", "grok"].contains(agent)
        (told, over) = (folder.appendingPathComponent("told"), folder.appendingPathComponent("over"))
        let start = saysItself ? says("working", app: agent) : ""
        w = try daemon(agents: [
            AgentManifest(
                id: agent, name: agent, command: "/usr/bin/perl",
                args: [
                    "-e", script, start, told.path, over.path, asks, keeps ? "1" : "", leftover,
                    agent == "grok" ? "1" : "0"
                ],
                hooks: saysItself ? nil : .settingsFile(env: "KELP_TEST_HOOKS", replaces: nil))
        ])
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent)).id
        let started = try #require(w.d.sessions.existing(id))
        live = started
        #expect(try await waitFor(30) { started.startedUp && started.takesPastes })
    }
    func shows(_ text: String) async throws -> Bool {
        try await w.c.call(SessionRead(id: id, screen: true)).contains(text)
    }
    func send(_ text: String, enter: Bool = true) async throws {
        _ = try await w.c.call(SessionSend(id: id, text: text, enter: enter))
    }
    func isOver(_ report: String = "") throws { try Data(report.utf8).write(to: over, options: .atomic) }
    /// What waits to be typed, over the chat's field or not.
    var waiting: [String] { live.state.withLock { ($0.dialog.held + $0.pendingPrompts).map(\.text) } }
}

private func says(_ state: String, app: String = "crush") -> String {
    "\u{1B}]7501;state=\(state):app=\(app)\u{07}"
}

private let words = "Say 1 thing about a play"
private let menu = "\u{203A} 1. Yes, proceed (y)\r\n  2. No", buttons = "\u{1B}[?25lAllow   Deny"

/// The words of a message neither give a permission that opens as they come, whatever letters they have, nor does their
/// Enter, and they go in once it is answered. Codex's is a numbered menu; Crush's isn't, but hides the cursor; Grok opens
/// it before it reads them; Claude Code tells it with a hook, and keeps its field beside it, where the words would be in
/// the way of the answer.
@Test(arguments: [
    ("codex", menu, false), ("crush", buttons, false), ("grok", buttons, false),
    ("claude", "Do you want to proceed?\r\n  1. Yes\r\n  2. No", true)
])
func aMessageDoesntAnswerAQuestionThatOpensAsItComes(agent: String, asks: String, isTold: Bool) async throws {
    let chat = try await Asking(agent, asks: asks, keeps: isTold)
    defer { chat.w.d.stop() }
    if !isTold { try Data().write(to: chat.told) }
    try await chat.send(words)
    if isTold {
        #expect(try await waitFor(10) { try await chat.shows("proceed?") })
        chat.live.hook(.waiting, message: "Allow git tag?", asker: "")
        try Data().write(to: chat.told)
    }
    #expect(try await waitFor(10) { chat.waiting == [words] })
    if isTold { #expect(try await waitFor(5) { try await chat.shows(words) == false }) }
    #expect(try await chat.shows("RAN") == false)
    try chat.isOver()
    if isTold { chat.live.hook(.working) }
    #expect(try await waitFor(20) { try await chat.shows("heard \(words);") })
    #expect(try await chat.shows("RAN") == false)
}

/// Nothing is typed while the field is away behind buttons, which is so until a moment after their answer. What went by
/// buttons that came and went as it was typed is typed again.
@Test(arguments: [true, false])
func aMessageWaitsForTheFieldToComeBack(isOpen: Bool) async throws {
    let chat = try await Asking("crush", asks: buttons)
    defer { chat.w.d.stop() }
    try Data().write(to: chat.told)
    if isOpen { chat.live.write(Data("x".utf8)) } else { try await chat.send(words) }
    #expect(try await waitFor(10) { try await chat.shows("Allow") })
    if isOpen {
        let inputs = chat.live.state.withLock(\.inputs)
        try await chat.send(words)
        for _ in 0..<3 { _ = chat.live.tick() }
        // Sending it counts as one, and typing it as one more.
        #expect(chat.waiting == [words] && chat.live.state.withLock(\.inputs) == inputs + 1)
    }
    try chat.isOver()
    #expect(try await waitFor(20) { try await chat.shows("heard \(words);") })
}

/// Words that were in the agent's field as a question opened are there again after the answer, unless the agent dropped
/// them. They go in once all the same, and not along with the next message when the user took them back, which may wait
/// for the turn's end. So it is when the chat showed the question.
@Test(arguments: [
    ("codex", menu, "is there"), ("codex", menu, "is dropped"), ("crush", says("blocked") + buttons, "is taken back"),
    ("crush", says("blocked") + buttons, "is taken back, and one is for later"),
    ("crush", says("blocked") + "\u{1B}[?25l" + menu, "is there")
])
func whatAQuestionLeftInTheFieldGoesOnce(agent: String, asks: String, leftover: String) async throws {
    let chat = try await Asking(agent, asks: asks, leftover: leftover), isLater = leftover.hasSuffix("later")
    let isTakenBack = leftover.hasPrefix("is taken back")
    defer { chat.w.d.stop() }
    try Data().write(to: chat.told)
    if !isLater { chat.live.state.withLock { $0.typedYet = true } }
    try await chat.send(words)
    #expect(try await waitFor(10) { chat.waiting == [words] })
    if isTakenBack {
        #expect(try await waitFor(10) { try await chat.w.c.call(SessionNext(id: chat.id, take: words)) })
        if isLater { _ = try await chat.w.c.call(SessionNext(id: chat.id, add: "And this")) }
        if !isLater { try await chat.send("And this") }
    }
    let isShown = asks.hasPrefix(says("blocked")) && asks.hasSuffix(menu)
    #expect(try await waitFor(10) { chat.live.state.withLock { $0.record.choices != nil } == isShown })
    try chat.isOver(agent == "crush" ? says("working") + (isLater ? says("done") : "") : "")
    #expect(try await waitFor(20) { try await chat.shows("heard \(isTakenBack ? "And this" : words);") })
    #expect(try await chat.shows("DEL") == (leftover != "is dropped"))
    #expect(try await chat.shows("RAN") == false)
}

/// A question that opens as the Enter comes takes that. The words are in the field again once it is answered, and get
/// another, ahead of what was sent meanwhile. So it is when the chat showed the question with its answers.
@Test(arguments: [buttons, "\u{1B}[?25l" + menu])
func aMessageWhoseEnterAQuestionTookGoesIn(asks: String) async throws {
    let chat = try await Asking("crush", asks: says("blocked") + asks, leftover: "at its Enter")
    defer { chat.w.d.stop() }
    try Data().write(to: chat.told)
    try await chat.send(words)
    #expect(
        try await waitFor(10) {
            chat.live.snapshot.status == .waiting && (chat.live.snapshot.choices != nil) == (asks != buttons)
        })
    try await chat.send("And this")
    // As if it had been open for a while.
    chat.live.state.withLock { $0.dialog.entered?.at = Date(timeIntervalSinceNow: -2) }
    try chat.isOver(says("working"))
    #expect(try await waitFor(20) { try await chat.shows("heard And this;") })
    let all = try await chat.w.c.call(SessionRead(id: chat.id))
    #expect(all.contains("heard \(words);") && !all.contains("RAN"))
}

/// The next message isn't glued to one that is still in the field: that gets its Enter first, also when nobody has
/// looked there yet.
@Test func theNextMessageGoesBehindOneLeftInTheField() async throws {
    let chat = try await Asking("crush", asks: "")
    defer { chat.w.d.stop() }
    try chat.isOver()   // nothing is asked
    chat.live.write(Data("\u{1B}[200~\(words)\u{1B}[201~".utf8))
    #expect(try await waitFor(10) { try await chat.shows("\u{203A} \(words)") })
    chat.live.state.withLock { $0.dialog.entered = (words, Date(timeIntervalSinceNow: -2)) }
    try chat.live.submit("And this", enter: true)
    #expect(try await waitFor(20) { try await chat.shows("heard And this;") })
    #expect(try await chat.w.c.call(SessionRead(id: chat.id)).contains("heard \(words);"))
}

/// OpenCode puts a message into its field again when its provider's limit ends the turn. It was heard: it gets no second
/// Enter, and the next one goes in without it.
@Test func aMessageGivenBackAsItsTurnFailedIsHeardOnce() async throws {
    let chat = try await Asking("crush", asks: "", leftover: "as its turn failed")
    defer { chat.w.d.stop() }
    try chat.isOver()   // nothing is asked
    try await chat.send(words)
    #expect(try await waitFor(20) { try await chat.shows("\u{203A} \(words)") && chat.live.snapshot.status == .error })
    // As if that had been a while ago.
    chat.live.state.withLock { $0.dialog.entered?.at = Date(timeIntervalSinceNow: -2) }
    try await chat.send("And this")
    #expect(try await waitFor(20) { try await chat.shows("heard And this;") })
    let all = try await chat.w.c.call(SessionRead(id: chat.id))
    #expect(all.components(separatedBy: "heard \(words)").count == 2)
}

/// What the user types behind them there is theirs: nothing is taken out or typed until they sent or cleared it.
@Test func whatTheUserTypesBehindALeftoverStays() async throws {
    let chat = try await Asking("codex", asks: menu, leftover: "is there"), gate = DispatchSemaphore(value: 0)
    defer { chat.w.d.stop() }
    try Data().write(to: chat.told)
    try await chat.send(words)
    #expect(try await waitFor(10) { chat.waiting == [words] })
    chat.live.sends.async { gate.wait() }   // their key comes before the words do
    try chat.isOver()
    #expect(try await waitFor(10) { try await chat.shows("\u{203A} \(words)") && chat.waiting.isEmpty })
    chat.live.userInput(Data("x".utf8))
    gate.signal()
    #expect(try await waitFor(10) { try await chat.shows("\(words)x") && chat.waiting == [words] })
    #expect(try await chat.shows("DEL") == false)
    chat.live.userInput(Data("\r".utf8))
    #expect(try await waitFor(10) { try await chat.shows("heard \(words)x;") })
    #expect(try await waitFor(20) { try await chat.shows("heard \(words);") })
}

/// Words sent over a form that Esc leaves open don't answer it: it stays told, and they wait over the chat's field until
/// it is over, whether the turn goes on then or not.
@Test(arguments: ["working", "idle"])
func wordsWaitForAFormThatEscLeavesOpen(then: String) async throws {
    let chat = try await Asking("crush", asks: says("blocked") + buttons)
    defer { chat.w.d.stop() }
    try Data().write(to: chat.told)
    chat.live.state.withLock { $0.typedYet = true }
    chat.live.write(Data("x".utf8))
    #expect(try await waitFor(10) { chat.live.snapshot.status == .waiting })
    _ = try await chat.w.c.call(SessionStop(id: chat.id, takes: true))
    try await chat.send(words)
    try await chat.send("And this")
    _ = chat.live.tick()
    #expect(chat.waiting == [words, "And this"] && chat.live.snapshot.next == nil, "it may close in a moment")
    #expect(try await waitFor(10) { chat.live.snapshot.next == [words, "And this"] })
    #expect(chat.live.snapshot.status == .waiting && chat.live.snapshot.nextHeld == 2)
    #expect(try await chat.shows("RAN") == false)
    try chat.isOver(says(then))
    #expect(try await waitFor(20) { try await chat.shows("heard And this;") })
    #expect(chat.live.snapshot.next == nil && chat.live.snapshot.nextHeld == nil)
}

/// A letter that answers in the terminal (Crush's "a") is no line begun there, for which each message from the chat would
/// be refused. One begun before the question still is.
@Test(arguments: ["", "half"])
func aLetterThatAnswersIsNoLineBegun(_ line: String) async throws {
    let chat = try await Asking("crush", asks: says("blocked") + buttons)
    defer { chat.w.d.stop() }
    try Data().write(to: chat.told)
    if line.isEmpty { chat.live.write(Data("x".utf8)) } else { chat.live.userInput(Data(line.utf8)) }
    #expect(try await waitFor(10) { chat.live.snapshot.status == .waiting })
    chat.live.userInput(Data("a".utf8))
    #expect(chat.live.state.withLock(\.kept.typing) == line)
}

/// What was held for a sign-in stays the user's to send, also once a later question held something for its answer.
@Test func whatASignInHeldStaysTheUsers() {
    var state = hooked()
    state.typedYet = true
    for (text, isSignIn) in [("first", true), ("second", false)] {
        (state.record.status, state.dialog.isSignIn) = (.waiting, isSignIn)
        state.pendingPrompts = [(text, false, false)]
        #expect(state.holdForAnswer() && state.pendingPrompts.isEmpty)
        state.record.status = .done
        #expect(state.holdForAnswer() == !isSignIn)
    }
    #expect(state.record.next == ["first"] && state.pendingPrompts.map(\.text) == ["second"])
}

/// OpenCode and Kilo hide the cursor as they draw too, and an agent without a question of its own hides it for less, as
/// one at rest may until it has shown its field. Crush asks there too.
@Test(arguments: [
    ("opencode", "\u{1B}[?25h\u{1B}[?2026l\u{1B}[?25lAllow\u{1B}[?2026l", true),
    ("crush", "\u{1B}[?25lKeep   Discard\u{1B}[?2026l", true),
    ("opencode", "\u{1B}[?25h\u{1B}[?2026l\u{1B}[?25l", false),
    ("opencode", "\u{1B}[?25lAllow\u{1B}[?2026l\u{1B}[?25h\u{1B}[?2026l", false), ("opencode", "Ready", false),
    ("copilot", "\u{1B}[?25l\u{1B}[?2026l", false)
])
func aFieldIsAwayWithItsCursor(agent: String, drawn: String, isAway: Bool) {
    var state = hooked()
    (state.record.agent, state.ring) = (agent, Data(drawn.utf8))
    state.detector.program("working")
    #expect(state.isAway == isAway)
    state.detector.program("done")
    #expect(state.isAway == (agent == "crush"))
    state.kept.showedField = true
    #expect(state.isAway == isAway)
}

/// What looks like a question each time the words come may be none: the fourth time they stay a draft, instead of going
/// in again and again.
@Test func wordsAreNotTypedForEver() async throws {
    let chat = try await Asking("codex", asks: menu)
    defer { chat.w.d.stop() }
    try Data().write(to: chat.told)
    chat.live.state.withLock { $0.dialog.holds = 3 }
    try await chat.send(words)
    #expect(try await waitFor(10) { chat.live.state.withLock(\.kept.draftWaiting) })
    #expect(chat.waiting.isEmpty)
    #expect(try await chat.shows("RAN") == false)
}

/// What was sent before a question and would be typed after it opened waits for the answer: in its order, a command
/// too, and as whose it was, so that a report doesn't come back as the user's word.
@Test func whatIsSentWaitsForTheAnswerAsWhatItWas() async throws {
    let chat = try await Asking("claude", asks: "")
    defer { chat.w.d.stop() }
    let live = chat.live, gate = DispatchSemaphore(value: 0)
    try chat.isOver()   // the question is only told
    live.sends.async { gate.wait() }
    try await chat.send(words)
    try await chat.send("/compact")
    live.state.withLock { state in
        live.type("a report", enter: true, paste: false, from: .report, &state)
        live.type("continue", enter: true, paste: false, from: .goOn, &state)
    }
    try await chat.send("a draft", enter: false)
    live.hook(.waiting, message: "Allow git tag?", asker: "")
    gate.signal()
    live.sends.sync {}
    let (prompts, reports) = live.state.withLock { ($0.dialog.held + $0.pendingPrompts, $0.reports) }
    #expect(prompts.map(\.text) == [words, "/compact", "a draft"] && prompts.map(\.draft) == [false, false, true])
    #expect(reports == ["a report"])
    let (goesOn, isOwed, isDraft) = live.state.withLock {
        ($0.record.continueAt != nil, !$0.kept.unheard.isEmpty, $0.kept.draftWaiting)
    }
    #expect(goesOn)
    #expect(!isOwed)
    #expect(!isDraft)
    #expect(try await chat.shows(words) == false)
}

/// A message that begins with a number stands in the agent's history with the mark of its input box, and on a full
/// screen is drawn again after it. It is no menu there. One that is open counts, whatever was drawn last (Grok's has no
/// mark, but its box is away), and so does a number when the box isn't on the screen, or a part of the screen is missing.
@Test(arguments: [
    ("›", "› Ask Codex to do anything", false), ("❯", "❯ ", false), ("❯", "│ ❯          │", false),
    ("›", menu, true), ("❯", "❯ 1. Yes\r\n  2. No", true), ("❯", "2 (●) Yes, proceed\r\n3 (○) No, reject", true),
    ("›", "", true), ("›", "› Ask Codex to do anything\u{1B}[?2026h", true)
])
func aNumberedMessageDrawnLastIsNoMenu(mark: String, below: String, isOpen: Bool) {
    var s = hooked()
    s.size = (40, 12)
    s.ring = Data("\u{1B}[9;1H\(below)\u{1B}[2;1H\(mark) 1. the queue\r\n  2. its tests\u{1B}[5;1HI have it.".utf8)
    #expect(s.menuOpen() == isOpen && s.readyForText(submits: true) == !isOpen)
}

/// So what is sent after such a message goes in.
@Test func whatIsSentAfterANumberedMessageGoesIn() async throws {
    let draw = #"printf '\033[2J\033[9;1H› \033[2;1H› 1. the queue\r\n  2. its tests\033[9;3H'"#
    let script = "stty -echo; \(draw); while read -r line; do \(draw); printf '\\033[12;1Hheard %s;' \"$line\"; done"
    let w = try daemon(agents: [
        AgentManifest(id: "asker", name: "Asker", command: "/bin/bash", args: ["-c", script])
    ])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "asker")).id
    for words in ["And after that?", "And in the end?"] {
        _ = try await w.c.call(SessionSend(id: id, text: words, enter: true))
        #expect(
            try await waitFor(20) {
                try await w.c.call(SessionRead(id: id, screen: true)).contains("heard \(words);")
            })
    }
    let live = try #require(w.d.sessions.existing(id))
    live.resize(cols: 61, rows: 23)
    #expect(live.state.withLock { $0.size?.cols } == 61)
}
