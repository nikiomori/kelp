import Testing

@testable import Agents

/// Each mark a shell sends, as the text between `OSC 133;` and its end.
@Test(arguments: [
    ("A", ShellMarks.Mark.prompt),
    ("A;aid=kelp", .prompt),
    ("B;aid=kelp", .input),
    ("C;aid=kelp;cmdline_url=make%20test%20%7C%20tee%20log", .command("make test | tee log")),
    ("C;aid=kelp;cmdline_url=echo%20h%C3%A9llo%3B%20ls", .command("echo héllo; ls")),
    ("C", .command(nil)),   // another shell's integration, which doesn't say the line
    ("D;2;aid=kelp", .ended(2)),
    ("D;0", .ended(0)),
    ("D", .ended(nil)),
    ("D;;aid=kelp", .ended(nil))
])
func aShellMarkIsRead(body: String, mark: ShellMarks.Mark) {
    #expect(ShellMarks.parse(body) == mark)
}

/// What isn't one of the four marks is no mark.
@Test(arguments: ["", "P;k=i", "E;ls", "Z", "a"])
func otherTextIsNoMark(body: String) {
    #expect(ShellMarks.parse(body) == nil)
}

/// Marks come amid output, either terminator ends one, one cut off at the end of a read is finished by the next, and
/// only those tagged `aid=kelp` are Kelp's own.
@Test func marksAreFoundInOutputAcrossReads() {
    var carry = ""
    let first = ShellMarks.scan(
        "out\u{1B}]133;D;1;aid=kelp\u{07}\u{1B}]133;A\u{1B}\\$ \u{1B}]7501;state=idle\u{07}\u{1B}]133;C;aid=ke",
        carry: &carry)
    #expect(first.map(\.mark) == [.ended(1), .prompt])
    #expect(first.map(\.kelp) == [true, false])
    #expect(!carry.isEmpty)
    let next = ShellMarks.scan("lp;cmdline_url=ls\u{07}junk \u{1B}]133;Q\u{07}", carry: &carry)
    #expect(next.map(\.mark) == [.command("ls")])
    #expect(next.map(\.kelp) == [true])
    #expect(carry.isEmpty)
}

/// A program's desktop notification is read as its line: OSC 9's text, OSC 777's body or else its title. ConEmu's
/// progress bar (`9;4;…`), an empty one and one with control characters say nothing.
@Test(arguments: [
    ("\u{1B}]9;Build finished\u{07}", ["Build finished"]),
    ("a\u{1B}]777;notify;Tests;All 120 passed\u{1B}\\b", ["All 120 passed"]),
    ("\u{1B}]777;notify;Deploy done;\u{07}", ["Deploy done"]),
    ("\u{1B}]9;4;1;50\u{07}\u{1B}]9;4;0\u{07}", []),
    ("\u{1B}]9;  \u{07}", []),
    ("\u{1B}]9;one\u{9B}two\u{07}\u{1B}]9;two\u{07}", ["two"])
])
func aProgramsNotificationIsReadAsItsLine(output: String, lines: [String]) {
    var carry = ""
    #expect(ProgramStatus.notifications(output, carry: &carry) == lines)
    #expect(carry.isEmpty)
}

/// One cut off at the end of a read is read with the next.
@Test func aNotificationCutOffIsReadWithTheNextRead() {
    var carry = ""
    #expect(ProgramStatus.notifications("x\u{1B}]9;Build fin", carry: &carry).isEmpty)
    #expect(ProgramStatus.notifications("ished\u{07}", carry: &carry) == ["Build finished"])
}
