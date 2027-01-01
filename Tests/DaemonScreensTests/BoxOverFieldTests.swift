import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What comes up by itself over an agent's field at rest (a new version, a plan's limit): OpenCode and Kilo hide
// the cursor under it, and nothing else tells.

/// A stand-in for OpenCode, whose cursor is in its field, behind a bar. A box is over that while the file `box` is
/// there. It takes every key, and they are written down: "E" for Esc, "R" for Return, "P" for a paste, "k" for any
/// other. A line sent from the field is `heard`; "Work" ends its turn a second after a box came. "/themes" opens a list
/// that Esc closes, unless it `stays`, and so does ⌃P. One that `blinks` hides its cursor for a second as it starts and
/// after a turn, one that `never` shows it has none, with a `late` one the box waits for the words, and one that `moves`
/// has a box that does. Every 3 s it draws its screen again, and says for which time ("look 1"), counted from its start
/// or from what came over the field.
private func agent(_ kind: String = "") async throws -> (a: Asked, live: LiveSession, box: URL) {
    let script = #"""
        use IO::Select; $| = 1; system('stty raw -echo');
        my ($kind, $box) = @ARGV;
        my ($in, $field, $rows, $over, $work, $looks) = (IO::Select->new(\*STDIN), '', 0, '', 0, 0);
        sub says { print "\e]7501;state=$_[0]:app=opencode\a" }
        sub press { open(my $f, '>>', $ENV{KEYS}); print $f $_[0]; close $f }
        sub frame { print "\e[?2026h\e[?25l$_[0]", $_[1] && $kind ne 'never' ? "\e[?25h" : '', "\e[?2026l" }
        sub field { $over = ''; frame("\e[8;1H\e[K\e[12;1H\e[K\xE2\x94\x83  $field", $_[0] // 1) }
        sub over { $over = $_[0]; $looks = 0; frame("\e7\e[8;1H$over  skip  confirm\e8", 0) }
        says('idle'); print "\e[?2004h\e[1;1HOpenCode"; field;
        sub blink { frame('', 0); select(undef, undef, undef, 1); field }
        blink if $kind eq 'blinks';
        while (1) {
            if ($over eq 'Update' && !-e $box) { field }
            if (!$over && -e $box && ($kind ne 'late' || length $field)) {
                over('Update');
                if ($work) { select(undef, undef, undef, 1); says('done'); $work = 0 }
            }
            if ($over eq 'Update' && $kind eq 'moves') { frame("\e7\e[9;1H" . $looks % 9 . "\e8", 0) }
            if (++$looks % 60 == 0) { frame("\e7\e[20;1Hlook " . $looks / 60 . "\e8", !$over) }
            $in->can_read(0.05) or next;
            sysread(STDIN, my $key, 1) or last;
            if ($key eq "\e" && $in->can_read(0.1)) {
                my $all = ''; $all .= $key while $all !~ /\e\[201~$/ && sysread(STDIN, $key, 1);
                press('P'); next if $over;
                $field .= $all =~ s/^\[200~|\e\[201~$//gr; field($kind eq 'late' && -e $box ? 0 : 1);
            } elsif ($key eq "\e") {
                press('E'); field if $over eq 'Themes' && $kind ne 'stays';
            } elsif ($key eq "\r") {
                press('R'); next if $over || !length $field;
                my $line = $field; $field = '';
                if ($line eq '/themes') { field; over('Themes'); next }
                says('working'); $rows++; print "\e[", 1 + $rows, ";1Hheard $line;"; field;
                if ($line eq 'Work') { $work = 1 } else { says('done'); blink if $kind eq 'blinks' }
            } elsif ($key eq "\x7f") { chop $field; field unless $over }
            elsif ($key eq "\x10") { over('Themes') }
            else { press('k'); $field .= $key unless $over; field unless $over }
        }
        """#
    let box = tmp().appendingPathComponent("box")
    let a = try await Asked(
        AgentManifest(
            id: "opencode", name: "OpenCode", command: "/usr/bin/perl", args: ["-e", script, kind, box.path],
            env: ["KEYS": tmp().path + "-keys"], quietSeconds: 1))
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(30) { live.startedUp && live.takesPastes })
    return (a, live, box)
}

private let words = "Say 1 thing about a play", asks = "Needs your answer"
extension Asked {
    fileprivate func send(_ text: String) async throws { _ = try await w.c.call(SessionSend(id: id, text: text)) }
    fileprivate func shows(_ text: String) async throws -> Bool {
        try await w.c.call(SessionRead(id: id, screen: true)).contains(text)
    }
    /// The lines it got, in their order.
    fileprivate func heard() async throws -> [String] {
        try await w.c.call(SessionRead(id: id, screen: true)).matches(of: /heard ([^;]*);/).map { String($0.1) }
    }
    fileprivate func opens(_ box: URL) async throws {
        try Data().write(to: box)
        #expect(try await waitFor(10) { try await shows("Update") })
    }
    /// The row asks what only the terminal answers.
    fileprivate func isTold() async throws -> Bool {
        try await waitFor(15) {
            guard let row = try await row() else { return false }
            return row.status == .waiting && row.summary == asks && row.choices == nil
        }
    }
}

/// The row says that something is asked in the terminal, also when nobody sends anything. A message gets no key into it,
/// and goes in once by itself when the box is gone. One that comes amid a turn is told when that is over.
@Test(arguments: [
    ("before the first message", ""), ("at rest", ""), ("at rest", "moves"), ("amid a turn", "")
])
func aBoxOverTheFieldTakesNothing(when: String, kind: String) async throws {
    let (a, _, box) = try await agent(kind), isFirst = when.hasPrefix("before")
    defer { a.w.d.stop() }
    if !isFirst {
        let line = when == "at rest" ? "Hello" : "Work"
        try await a.send(line)
        #expect(try await waitFor(20) { try await a.heard() == [line] })
        #expect(try await waitFor(10) { try await a.row()?.status == (line == "Work" ? .working : .done) })
    }
    try await a.opens(box)
    let before = a.pressed ?? ""
    #expect(try await a.isTold())
    try await a.send(words)
    if !isFirst { #expect(try await waitFor(10) { try await a.row()?.next == [words] }) }
    #expect(try await waitFor(15) { try await a.shows("look 2") })   // the box is drawn again
    #expect(try a.w.d.sessions.trail(a.id)?.read().matches(of: /something is over its field/).count == 1)
    #expect(try await a.row()?.status == .waiting)
    #expect(a.pressed ?? "" == before)
    try FileManager.default.removeItem(at: box)
    #expect(try await waitFor(20) { try await a.heard().last == words })
    #expect(try await waitFor(10) { try await a.row()?.status == .done })
    #expect(try await a.heard().filter { $0 == words }.count == 1)
    #expect(try await a.row()?.next == nil)
}

/// One that opens over the words, before their Return, gets none. They are sent once when it is gone.
@Test func aBoxThatOpensBeforeTheReturnGetsNone() async throws {
    let (a, live, box) = try await agent("late")
    defer { a.w.d.stop() }
    try Data().write(to: box)
    try await a.send(words)
    #expect(try await waitFor(10) { try await a.shows("Update") })
    #expect(try await waitFor(10) { live.state.withLock { !($0.pendingPrompts + $0.dialog.held).isEmpty } })
    #expect(a.pressed == "P")
    try FileManager.default.removeItem(at: box)
    #expect(try await waitFor(20) { try await a.heard() == [words] })
}

/// What Kelp types by itself waits as well, and goes in once: a report of a chat that it started, a routine's words, and
/// "continue".
@Test(arguments: ["a report", "a routine", "continue"]) func whatKelpTypesWaitsForTheBoxToo(what: String) async throws {
    let (a, live, box) = try await agent()
    defer { a.w.d.stop() }
    try await a.send("Hello")
    #expect(try await waitFor(20) { try await a.heard() == ["Hello"] })
    #expect(try await waitFor(10) { try await a.row()?.status == .done })
    try await a.opens(box)
    let before = a.pressed ?? ""
    switch what {
    case "a report": #expect(live.report(what))
    case "a routine": live.queuePrompt(what)
    default: live.state.withLock { $0.record.continueAt = Date() }
    }
    #expect(try await a.isTold())
    #expect(try await waitFor(15) { try await a.shows("look 2") })
    #expect(a.pressed ?? "" == before)
    try FileManager.default.removeItem(at: box)
    #expect(try await waitFor(20) { try await a.heard() == ["Hello", what] })
}

/// A cursor that is away for a moment as an agent starts or rests again is no question, nor is one that it never shows:
/// what is sent goes in as ever.
@Test(arguments: ["blinks", "never"]) func aCursorAwayIsNoBoxByItself(kind: String) async throws {
    let (a, live, _) = try await agent(kind)
    defer { a.w.d.stop() }
    #expect(try await waitFor(15) { try await a.shows("look 1") })
    #expect(live.state.withLock(\.kept.showedField) == (kind == "blinks"))
    try await a.send(words)
    #expect(try await waitFor(20) { try await a.heard() == [words] })
    #expect(try await waitFor(15) { try await a.shows("look 2") })
    #expect(a.told.isEmpty)
}

/// A list that the user opened with a command hides the cursor too. A message closes it with one Esc, as any other. One
/// that this leaves open has the message wait, and the row names the command.
@Test(arguments: ["", "stays"]) func aListOfACommandIsClosedAsEver(kind: String) async throws {
    let (a, _, _) = try await agent(kind)
    defer { a.w.d.stop() }
    try await a.send("/themes")
    #expect(try await waitFor(10) { try await a.shows("Themes") })
    #expect(try await waitFor(15) { try await a.shows("look 1") })
    #expect(a.told.isEmpty)
    try await a.send(words)
    if kind.isEmpty {
        #expect(try await waitFor(20) { try await a.heard() == [words] })
        #expect(a.pressed == "kkkkkkkREPR")
    } else {
        #expect(try await waitFor(20) { try await a.row()?.summary == "/themes" })
        #expect(a.pressed == "kkkkkkkRE")
    }
}

/// One opened with a key in the terminal is no news to who did that. It is told once a message waits for it.
@Test func aListOpenedWithAKeyIsToldOnlyForAMessage() async throws {
    let (a, live, _) = try await agent()
    defer { a.w.d.stop() }
    live.userInput(Data([0x10]))
    #expect(try await waitFor(10) { try await a.shows("Themes") })
    #expect(try await waitFor(15) { try await a.shows("look 1") })
    #expect(a.told.isEmpty)
    try await a.send(words)
    #expect(try await a.isTold())
    #expect(a.pressed == nil)
}

/// The field was shown once a whole frame has the cursor behind the field's mark: on an empty screen, which some starts
/// have for a moment, it is no field. That goes over an update of Kelp's.
@Test(arguments: [
    ("opencode", "\u{2503}  \u{1B}[?25h\u{1B}[?2026l", true), ("grok", "\u{276F} \u{1B}[?25h\u{1B}[?2026l", false),
    ("opencode", "\u{1B}[?25h\u{1B}[?2026l", false), ("opencode", "\u{2503}  \u{1B}[?25h", false),
    ("opencode", "\u{2503}  \u{1B}[?25l\u{1B}[?2026l", false), ("opencode", "\u{2503}  \u{1B}[?2026l", false),
    ("copilot", "\u{276F} \u{1B}[?25h\u{1B}[?2026l", false)
])
func aFieldIsShownWithItsCursor(agent: String, drawn: String, isShown: Bool) throws {
    var state = hooked()
    (state.record.agent, state.ring, state.size) = (agent, Data("\u{1B}[2J\u{1B}[5;1H\(drawn)".utf8), (40, 12))
    state.noteField(in: 5)
    let kept = try JSONDecoder().decode(LiveSession.Kept.self, from: JSONEncoder().encode(state.kept))
    #expect(state.kept.showedField == isShown && kept.showedField == isShown)
}
