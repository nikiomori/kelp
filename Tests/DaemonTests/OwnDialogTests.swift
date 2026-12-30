import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

// A dialog of the agent's own that the user left open ("/config"). No agent tells of it.

/// A stand-in for an agent that says "working" and "done" itself, unless it is `silent` or has hooks for that. A line
/// sent from its field, behind `mark`, is `heard`. "/config" opens a dialog that swallows what is typed, and Return
/// there changes a setting (`SET`). In one with `numbers` it is a menu. Esc closes it, the second one when it `stays`
/// after the first. An `odd` one has another mark from then on instead, and no use for Esc; nor has one that shows a
/// `hint` at it. A `late` one begins a turn with it, a second later. A `busy` one shows late what is typed. Its keys are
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
            print $kind =~ /numbers/ ? "${mark}1. $at: On\r\n  2. Off\e[14;3H" : "  $at: ";
        }
        sub put {
            if ($at ne 'field') { return }
            if ($kind eq 'busy' && $field eq '') { select(undef, undef, undef, 0.8) }
            $field .= $_[0]; field;
        }
        says('idle'); print "\e[?2004h\e[1;1HPi"; field;
        while (sysread(STDIN, my $key, 1)) {
            if ($key eq "\e" && $in->can_read(0.1)) {
                my $all = ''; $all .= $key while $all !~ /^\[A|\e\[201~$/ && sysread(STDIN, $key, 1);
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
                my $line = $field; $field = '';
                if ($line eq '/config' && $marks{$kind}) { $mark = $marks{$kind}; field; next }
                if ($line eq '/config' && $kind eq 'late') {
                    print "\e[12;1H\e[JReading"; select(undef, undef, undef, 1); says('working'); next;
                }
                if ($line eq '/config') { dialog('search'); next }
                says('working'); $rows++; print "\e[", 2 + $rows, ";1Hheard $line;"; field;
                says('done') if $line ne 'Work';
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
}

/// A message closes it with one Esc and goes in, once. Pi has nothing before its field, and another agent's mark
/// changes with its mode. Opened in the terminal it is the same, also after a question. A menu is known by its numbers,
/// whatever is known of the field.
@Test(arguments: [
    ("\u{276F} ", "", false), ("  \u{2502} * ", "", false), ("", "", false), ("\u{276F} ", "", true),
    ("\u{276F} ", "numbers", false), ("\u{276F} ", "numbers", true)
])
func aDialogOfTheAgentsOwnIsClosedForAMessage(mark: String, kind: String, inTerminal: Bool) async throws {
    let (a, live) = try await agent(mark, kind)
    defer { a.w.d.stop() }
    if inTerminal {
        if kind.isEmpty { try await a.meets() }
        live.state.withLock { state in
            state.dialog.before = .done
            state.dialogOver()
        }
        live.userInput(Data("/config\r".utf8))
        #expect(try await waitFor(10) { try await a.shows("search:") })
    } else {
        try await a.opensDialog()
    }
    try await a.send(next)
    #expect(try await waitFor(20) { try await a.heard().last == next })
    #expect(try await a.shows("SET") == false)
    #expect(a.pressed?.hasSuffix("REPR") == true && a.escapes == 1, "\(a.pressed ?? "")")
}

/// The command itself is enough to know the field by, also when the agent shows it late.
@Test func theFieldIsKnownByACommandShownLate() async throws {
    let (a, _) = try await agent("\u{276F} ", "busy")
    defer { a.w.d.stop() }
    try await a.send("/config")
    #expect(try await waitFor(10) { try await a.shows("search:") })
    try await a.send(next)
    #expect(try await waitFor(20) { try await a.heard() == [next] })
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

/// A menu with nothing typed or sent since the turn ended is the agent's question, which no message closes. One that the
/// user left open keeps the agent from being opened again, and what they didn't just send waits for them to close it.
@Test func onlyAMessageClosesAMenuAndOnlyTheUsersOwn() async throws {
    let (a, live) = try await agent("\u{276F} ", "numbers")
    defer { a.w.d.stop() }
    try await a.opensDialog()
    live.state.withLock { state in
        #expect(state.takes(draft: false) && !state.takes(draft: true) && !state.readyForText(submits: true))
        #expect(!state.rests)
        state.record.statusAt = Date()
        #expect(!state.takes(draft: false))
    }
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
/// works, begins to (`late`) or may (`silent`). An agent that draws its field in another way than before (`odd`,
/// `hint`) gets one, which opens nothing, and the message goes in as ever.
@Test(arguments: ["an old message", "nothing sent yet", "at work", "late", "silent", "odd", "hint"])
func aMessageGoesIntoAnyOtherField(kind: String) async throws {
    let isOdd = ["odd", "hint"].contains(kind), (a, live) = try await agent("\u{2503} ", kind)
    defer { a.w.d.stop() }
    if kind != "nothing sent yet" { try await a.meets() }
    if kind == "at work" {
        try await a.send("Work")
        #expect(try await waitFor(10) { try await a.heard().last == "Work" })
    }
    if let shown = ["odd": "$", "hint": ">", "late": "Reading"][kind] {
        try await a.send("/config")
        #expect(try await waitFor(10) { try await a.shows(shown) })
    } else if kind == "an old message" {
        live.userInput(Data("\u{1B}[A".utf8))
        #expect(try await waitFor(10) { try await a.shows("\u{2503} Hello there") })
    } else {
        let rests = kind == "silent"   // once its screen is quiet, which is a guess
        if rests { #expect(try await waitFor(10) { live.snapshot.status == .done }) }
        live.write(Data("/config\r".utf8))
        #expect(try await waitFor(10) { try await a.shows("search:") && (!rests || live.snapshot.status == .done) })
    }
    try await a.send(next)
    if isOdd || ["an old message", "late"].contains(kind) {
        let all = kind == "an old message" ? "Hello there\(next)" : next
        #expect(try await waitFor(20) { try await a.heard().last == all })
    } else {
        #expect(try await waitFor(20) { try await a.shows("SET") })   // Limit: lost, as nothing tells it
    }
    #expect(a.escapes == (isOdd ? 1 : 0))
}

/// The mark of each agent's field, by a message that stands in it, and what isn't the field: the cursor's row of its
/// dialogs, as they were drawn. Claude Code's "!" and Copilot's other modes have a sign of their own.
@Test(arguments: [
    ("Look at it", "\u{276F}\u{A0}Look at it", ">", "!\u{A0}", ["  \u{2315} ", "  \u{2190}/\u{2192} to select"]),
    ("Look at it", "\u{203A} Look at it", ">", "\u{203A} ", ["  Search  "]),
    ("Look at it", " \u{2503} Look at it", "\u{2503}", " \u{2503} ", ["  Search: "]),
    ("Look at it", "  \u{2502} \u{276F} Look at it", "\u{2502}>", "  \u{2502} \u{276F} ", ["  \u{2502}         "]),
    ("Look at it", "\u{2570}\u{2500} Look at it", "\u{2570}\u{2500}", "\u{2570}\u{2500} ", ["", "> "]),
    ("Look at it", "Look at it", "", "", ["> "]),
    ("Look at it", "  > Look at it", ">", "  * ", ["  Enter to select"]),
    ("Look at it", "  \u{2503}  Look at it", "\u{2503}", "                 \u{2503}  ", ["  Themes      "]),
    ("Look at it", "\u{276F} [Image #1] Look at it", nil, "", []), ("Look at\nit", "  it", nil, "", [])
])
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
    (["\u{276F} said before", "", "  Search"], ">", false), (["Look at it"], "", false)
])
func theFieldIsKnownWithWordsInIt(rows: [String], mark: String, isField: Bool) {
    #expect(LiveSession.isField(rows, after: mark, isEmpty: false) == isField)
}
