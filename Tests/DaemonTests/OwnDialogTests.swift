import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

// A dialog of the agent's own that the user left open ("/config"). No agent tells of it.

/// A stand-in for an agent that says "working" and "done" itself, unless it is `silent` or has hooks for that. A line
/// sent from its field, behind `mark`, is `heard`. "/config" opens a dialog that swallows what is typed, and Return
/// there changes a setting (`SET`). In one with `numbers` it is a menu, and in one that is `over` a message the
/// cursor's row begins with that one's bar. Esc closes it, the second one when it `stays` after the first. An `odd` one
/// has another mark from then on instead, and no use for Esc; nor has one that shows a `hint` at it, or that `moved` by
/// itself after a turn. A `late` one begins a turn with it, a second later, and a `slow` one draws for five before it
/// says so. A `busy` one shows late what is typed, and a `lazy` one its dialog. One opened `amid` a turn is there when
/// that is over. One that it's `unknown` to leaves it in its field. "Plan" ends its turn with the menu. Its keys are
/// written down: "E" for Esc, "R" for Return, "P" for a paste.
private func agent(_ mark: String, _ kind: String = "", hooked: Bool = false) async throws -> (Asked, LiveSession) {
    let script = #"""
        use IO::Select; $| = 1; system('stty raw -echo');
        my ($mark, $kind) = @ARGV; my ($in, $at, $field, $rows) = (IO::Select->new(\*STDIN), 'field', '', 0);
        my %marks = (odd => '$ ', hint => '> ');
        sub says { print "\e]7501;state=$_[0]:app=pi\a" if $kind ne 'silent' }
        sub press { open(my $f, '>>', $ENV{KEYS}); print $f $_[0]; close $f }
        sub field { $at = 'field'; print "\e[12;1H\e[J$mark$field" }
        sub dialog {
            $at = $_[0]; print "\e[12;1H\e[J  Settings\r\n\r\n";
            print $kind =~ /numbers/ ? "${mark}1. $at: On\r\n  2. Off\e[14;3H"
                : $kind eq 'over' ? "  $at:\r\n" . $mark . ' ' x 20 : "  $at: ";
        }
        sub put {
            if ($at ne 'field') { return }
            if ($kind eq 'busy' && $field eq '') { select(undef, undef, undef, 0.8) }
            $field .= $_[0]; field;
        }
        says('idle'); print "\e[?2004h\e[1;1HPi"; field;
        while (sysread(STDIN, my $key, 1)) {
            if ($key eq "\e" && $in->can_read(0.1)) {
                my $all = ''; $all .= $key while $all !~ /^\[[AB]|\e\[201~$/ && sysread(STDIN, $key, 1);
                if ($all =~ s/^\e//) { press('E') }   # it read them late
                if ($all eq '[B') { next }
                if ($all eq '[A') { $field = 'Hello there'; field; next }
                press('P'); put($all =~ s/^\[200~|\e\[201~$//gr);
            } elsif ($key eq "\e") {
                press('E');
                if ($kind eq 'hint') { print "\e7\e[11;1HEsc again to clear\e8" }
                if ($at eq 'field') { next }
                if ($at eq 'search' && $kind =~ /stays/) { dialog('list') } else { field }
            } elsif ($key eq "\r") {
                press('R');
                if ($at ne 'field') { print "\e[2;1HSET"; next }
                if ($field eq '/config' && $kind eq 'unknown') { next }
                my $line = $field; $field = '';
                if ($line eq '/config' && $marks{$kind}) { $mark = $marks{$kind}; field; next }
                if ($line eq '/config' && $kind eq 'late') {
                    print "\e[12;1H\e[JReading"; select(undef, undef, undef, 1); says('working'); next;
                }
                if ($line eq '/config' && $kind eq 'slow') {
                    for (1..20) { print "\e[12;1H\e[JReading $_"; select(undef, undef, undef, 0.25) }
                    says('working'); select(undef, undef, undef, 0.5); says('done'); field; next;
                }
                if ($line eq '/config') {
                    if ($kind eq 'lazy') { field; select(undef, undef, undef, 0.5) }
                    dialog('search');
                    if ($kind eq 'amid') { select(undef, undef, undef, 0.5); says('done') }
                    next;
                }
                if ($kind eq 'moved') { $mark = '$ ' }
                says('working'); $rows++; print "\e[", 2 + $rows, ";1Hheard $line;"; field;
                if ($line eq 'Plan') { dialog('list'); select(undef, undef, undef, 0.5) }
                says('done') if $line ne 'Work';
            } elsif ($key eq "\x7f") {
                if ($at eq 'field') { chop $field; field }
            } else { put($key) }
        }
        """#
    let a = try await Asked(
        AgentManifest(
            id: "pi", name: "Pi", command: "/usr/bin/perl", args: ["-e", script, mark, kind],
            env: ["KEYS": tmp().path + "-keys"], quietSeconds: 1,
            hooks: hooked ? .settingsFile(env: "KELP_TEST_HOOKS", replaces: nil) : nil))
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(30) { live.startedUp && live.takesPastes })
    return (a, live)
}
private let next = "And this"
extension Asked {
    fileprivate func send(_ text: String) async throws { _ = try await w.c.call(SessionSend(id: id, text: text)) }
    fileprivate func shows(_ text: String) async throws -> Bool {
        try await w.c.call(SessionRead(id: id, screen: true)).contains(text)
    }
    /// The lines it got, in their order.
    fileprivate func heard() async throws -> [String] {
        try await w.c.call(SessionRead(id: id, screen: true)).matches(of: /heard ([^;]*);/).map { String($0.1) }
    }
    /// Its first turn, and more of them until its field was seen with a message in it: a busy Mac may be too slow.
    fileprivate func meets() async throws {
        func isKnown() -> Bool { w.d.sessions.existing(id)?.state.withLock { $0.dialog.mark } != nil }
        for _ in 0..<6 where !isKnown() {
            let before = try await heard().count
            try await send("Hello there")
            #expect(try await waitFor(20) { try await heard().count > before })
            try await answers("Hello there")
        }
        try #require(isKnown())
    }
    /// Its turn on `text`, to the end.
    fileprivate func answers(_ text: String) async throws {
        #expect(try await waitFor(20) { try await heard().last == text })
        if w.d.sessions.existing(id)?.state.withLock({ $0.agent.hooks }) != nil {
            for event in ["working", "done"] { _ = try await w.c.call(SessionHook(id: id, event: event)) }
        }
        #expect(try await waitFor(10) { try await row()?.status == .done })
    }
    fileprivate func opensDialog() async throws {
        try await meets()
        try await send("/config")
        #expect(try await waitFor(10) { try await shows("search:") })
    }
    fileprivate var escapes: Int { pressed?.filter { $0 == "E" }.count ?? 0 }
    /// Whether its trail says what an Esc did.
    fileprivate func notes(_ line: String) throws -> Bool { try w.d.sessions.trail(id)?.read().contains(line) == true }
}

/// A message closes it with one Esc and goes in, once. Pi has nothing before its field, and another agent's mark
/// changes with its mode. Opened in the terminal it is the same, or amid a turn, also after a question. One that comes
/// up late isn't there yet as the message is sent. A menu is known by its numbers, whatever is known of the field. A
/// message behind it may have the field's own bar.
@Test(arguments: [
    ("\u{276F} ", "", false), ("  \u{2502} * ", "", false), ("", "", false), ("\u{276F} ", "", true),
    ("\u{276F} ", "lazy", false), ("\u{276F} ", "amid", false), ("\u{276F} ", "numbers", false),
    ("\u{276F} ", "numbers", true), ("  \u{2503}  ", "over", false), ("  \u{2503}  ", "over", true)
])
func aDialogOfTheAgentsOwnIsClosedForAMessage(mark: String, kind: String, inTerminal: Bool) async throws {
    let (a, live) = try await agent(mark, kind)
    defer { a.w.d.stop() }
    if kind != "numbers" || !inTerminal { try await a.meets() }
    if kind == "amid" {
        try await a.send("Work")
        #expect(try await waitFor(10) { try await a.heard().last == "Work" && live.snapshot.status == .working })
    }
    if inTerminal { live.userInput(Data("/config\r".utf8)) } else { try await a.send("/config") }
    if kind == "lazy" {   // it took the command, and its field is back
        #expect(try await waitFor(10) { a.pressed?.hasSuffix("RR") == true })
        #expect(try await waitFor(10) { try await !a.shows("/config") })
    } else {
        #expect(try await waitFor(10) { try await a.shows("search:") && live.snapshot.status != .working })
    }
    if inTerminal { live.userInput(Data("\u{1B}[B".utf8)) }
    live.state.withLock { state in
        state.dialog.before = .done
        state.dialogOver()
    }
    try await a.send(next)
    #expect(try await waitFor(20) { try await a.heard().last == next })
    #expect(try await a.shows("SET") == false)
    #expect(a.pressed?.hasSuffix("REPR") == true && a.escapes == 1, "\(a.pressed ?? "")")
    #expect(try a.notes("an Esc closed what was over its field"))
}

/// The command itself is enough to know the field by, also when the agent shows it late and a message is sent right
/// behind it, before that.
@Test(arguments: [false, true]) func theFieldIsKnownByACommandShownLate(atOnce: Bool) async throws {
    let (a, _) = try await agent("\u{276F} ", "busy")
    defer { a.w.d.stop() }
    try await a.send("/config")
    if !atOnce { #expect(try await waitFor(10) { try await a.shows("search:") }) }
    try await a.send(next)
    #expect(try await waitFor(20) { try await a.heard() == [next] })
    #expect(a.escapes == 1)
}

/// What is still open after that is the user's to close. The row says so with the command's name, and what was sent
/// waits and goes in by itself, in its order. A key that works in the dialog answers nothing.
@Test(arguments: [(false, false), (true, false), (false, true)])
func aDialogThatStaysIsTheUsersToClose(byAMessage: Bool, hooked: Bool) async throws {
    let (a, live) = try await agent("\u{276F} ", "stays", hooked: hooked)
    defer { a.w.d.stop() }
    try await a.opensDialog()
    try await a.send(next)
    #expect(try await waitFor(20) { live.snapshot.status == .waiting && live.snapshot.next == [next] })
    let row = live.snapshot
    #expect(row.summary == "/config" && row.choices == nil && a.escapes == 1)
    #expect(try a.notes("over its field, also after an Esc"))
    live.userInput(Data("\r".utf8))
    #expect(try await waitFor(10) { try await a.shows("SET") })
    for _ in 0..<3 { _ = live.tick() }
    #expect(live.snapshot.status == .waiting && a.escapes == 1)
    if byAMessage {   // the chat's next message closes what the row asks
        _ = try await a.w.c.call(SessionStop(id: a.id, takes: true))
        try await a.send("And then")
    } else {
        live.userInput(Data([0x1B]))
    }
    try await a.answers(byAMessage ? "And then" : next)
    #expect(live.snapshot.next == nil)
    #expect(try await a.heard().drop { $0 == "Hello there" } == [next] + (byAMessage ? ["And then"] : []))
    #expect(a.escapes == 2)
}

/// Two messages sent one right after the other wait both.
@Test(arguments: ["stays", "stays, numbers"])
func theSecondMessageWaitsForTheDialogToo(kind: String) async throws {
    let (a, live) = try await agent("\u{276F} ", kind)
    defer { a.w.d.stop() }
    try await a.opensDialog()
    try await a.send(next)
    try await a.send("And then")
    #expect(try await waitFor(20) { live.snapshot.next == [next, "And then"] })
    #expect(a.escapes == 1)
}

/// A menu with nothing typed and no command sent since the turn ended is the agent's question, which no message closes.
/// One that the user left open keeps the agent from being opened again, and what they didn't just send waits until they
/// close it.
@Test func onlyAMessageClosesAMenuAndOnlyTheUsersOwn() async throws {
    let (a, live) = try await agent("\u{276F} ", "numbers")
    defer { a.w.d.stop() }
    try await a.opensDialog()
    live.state.withLock { state in
        #expect(state.takes(draft: false) && !state.takes(draft: true) && !state.readyForText(submits: true))
        #expect(!state.rests)
        state.sent(next)   // lost in it
        #expect(state.takes(draft: false))
        let ended = state.record.statusAt
        state.record.statusAt = Date()
        #expect(!state.takes(draft: false))
        (state.record.statusAt, state.dialog.command) = (ended, nil)
        state.sent(next)
        #expect(!state.takes(draft: false))
    }
}

/// The menu that a turn ended with is the agent's question once the row says so, whatever was pressed in it since. No
/// Esc takes it away: the message is its answer, or waits for that.
@Test func aQuestionThatATurnEndedWithStays() async throws {
    let (a, live) = try await agent("\u{276F} ", "numbers")
    defer { a.w.d.stop() }
    try await a.meets()
    try await a.send("Plan")
    #expect(try await waitFor(10) { live.snapshot.status == .waiting && live.snapshot.choices == ["list: On", "Off"] })
    live.userInput(Data("\u{1B}[B".utf8))
    try await a.send(next)
    #expect(try await waitFor(10) { live.snapshot.next == [next] })
    #expect(live.snapshot.status == .waiting && a.escapes == 0)
}

/// While the user types in the dialog it stays. What isn't to be sent goes where they type.
@Test func aDialogTheUserTypesInStays() async throws {
    let (a, live) = try await agent("\u{276F} ")
    defer { a.w.d.stop() }
    try await a.opensDialog()
    live.userInput(Data("mod".utf8))
    _ = try await a.w.c.call(SessionSend(id: a.id, text: next, enter: false))
    #expect(try await waitFor(10) { a.pressed?.hasSuffix("PRRP") == true })
}

/// The field gets no Esc: with an old message in it (↑), for an agent that no text was seen in the field of, or that
/// works, begins to (`late`, `slow`) or may (`silent`), nor when nothing was typed since its turn (`moved`). An agent
/// that draws its field in another way after a command (`odd`, `hint`) gets one, which opens nothing, and the message
/// goes in as ever. A command that it doesn't know (`unknown`) is taken out before it.
@Test(arguments: [
    "an old message", "nothing sent yet", "at work", "late", "slow", "silent", "moved", "odd", "hint", "unknown"
])
func aMessageGoesIntoAnyOtherField(kind: String) async throws {
    let isOdd = ["odd", "hint"].contains(kind), (a, live) = try await agent("\u{2503} ", kind)
    defer { a.w.d.stop() }
    if kind != "nothing sent yet" { try await a.meets() }
    if kind == "at work" {
        try await a.send("Work")
        #expect(try await waitFor(10) { try await a.heard().last == "Work" })
    }
    if kind == "moved" {
        #expect(try await waitFor(10) { try await a.shows("$") })
    } else if let shown = ["odd": "$", "hint": ">", "late": "Reading", "slow": "Reading", "unknown": "/config"][kind] {
        try await a.send("/config")
        #expect(try await waitFor(10) { try await a.shows(shown) })
    } else if kind == "an old message" {
        live.userInput(Data("\u{1B}[A".utf8))
        #expect(try await waitFor(10) { try await a.shows("\u{2503} Hello there") })
    } else {
        let rests = kind == "silent"   // once its screen is quiet, which is a guess
        if rests { #expect(try await waitFor(10) { live.snapshot.status == .done }) }
        live.userInput(Data("/config\r".utf8))
        #expect(try await waitFor(10) { try await a.shows("search:") && (!rests || live.snapshot.status == .done) })
        live.userInput(Data("\u{1B}[B".utf8))
    }
    try await a.send(next)
    if isOdd || ["an old message", "late", "slow", "moved", "unknown"].contains(kind) {
        let all = kind == "an old message" ? "Hello there\(next)" : next
        #expect(try await waitFor(20) { try await a.heard().last == all })
    } else {
        #expect(try await waitFor(20) { try await a.shows("SET") })   // Limit: lost, as nothing tells it
    }
    #expect(a.escapes == (isOdd ? 1 : 0))
    #expect(try a.notes("an Esc closed nothing") == isOdd)
}

/// The mark of each agent's field, by a message that stands in it, and what isn't the field: the cursor's row of its
/// dialogs, as they were drawn. Claude Code's "!" and Copilot's other modes have a sign of their own. OpenCode's field
/// is further in on its first page and less so in a narrow window. Its dialogs lie over the user's messages.
@Test(
    arguments: [
        ("Look at it", "\u{276F}\u{A0}Look at it", ">", "!\u{A0}", ["  \u{2315} ", "  \u{2190}/\u{2192} to select"]),
        ("Look at it", "\u{203A} Look at it", ">", "\u{203A} ", ["  Search  "]),
        ("Look at it", " \u{2503} Look at it", "\u{2503}", " \u{2503} ", ["  Search: "]),
        ("Look at it", "  \u{2502} \u{276F} Look at it", "\u{2502}>", "  \u{2502} \u{276F} ", ["  \u{2502}         "]),
        ("Look at it", "\u{2570}\u{2500} Look at it", "\u{2570}\u{2500}", "\u{2570}\u{2500} ", ["", "> "]),
        ("Look at it", "Look at it", "", "", ["> "]),
        ("Look at it", "  > Look at it", ">", "  * ", ["  Enter to select"]),
        ("Look at it", "  \u{2503}  Look at it", "\u{2503}", " \u{2503} ", ["  Themes      ", "  \u{2503}          "]),
        ("Look at it", "                 \u{2503}  Look at it", "\u{2503}", "                 \u{2503}  ", []),
        ("Look at it", "  \u{2503}          Look at it", nil, "", []),
        ("Look at it", "\u{276F} [Image #1] Look at it", nil, "", []), ("Look at\nit", "  it", nil, "", [])
    ] as [(String, String, String?, String, [String])])
func theFieldIsKnownByItsMark(text: String, row: String, mark: String?, empty: String, others: [String]) {
    #expect(LiveSession.mark(before: text, in: row) == mark)
    guard let mark else { return }
    #expect(LiveSession.isField(["old", empty], after: mark, isEmpty: true))
    #expect(!LiveSession.isField([row], after: mark, isEmpty: true))
    for other in others { #expect(!LiveSession.isField([row, other], after: mark, isEmpty: true)) }
}

/// ↑ leaves an old message in the field: its mark is before the first of its rows, as far as the field goes.
@Test(arguments: [
    (["\u{276F}\u{A0}Look at it", "  and at this"], ">", true), (["\u{2503}  Look", "\u{2503}  at"], "\u{2503}", true),
    (["\u{276F} said before", "\u{2500}\u{2500}", "  Settings", "  \u{2315} "], ">", false),
    (["\u{276F} said before", "", "  Search"], ">", false), (["Look at it"], "", false),
    (["\u{276F} said before", "\u{2502}        \u{2502}", "  mod"], ">", false),
    (["\u{2503}  said before", "\u{2503}         mod"], "\u{2503}", false),
    (["\u{2503}  said before", "          mod"], "\u{2503}", false), (["\u{276F}      at"], ">", true)
])
func theFieldIsKnownWithWordsInIt(rows: [String], mark: String, isField: Bool) {
    #expect(LiveSession.isField(rows, after: mark, isEmpty: false) == isField)
}
