import Foundation
import Testing

@testable import Agents

private let esc = "\u{1B}"

/// A terminal that shows only the tail of an agent's output starts in what the agent set at its start: what Claude Code
/// and Pi print there, the two screens' keyboard flags apart, and what reads back the same over an update.
@Test(arguments: [
    // Claude Code: each push follows a pop
    ("[?2004h[?2031h[?1049h[?1003h[<u[>5u[>4;2m[<u[>5u[>4;2m", "[?2004h[?2031h[?1049h[?1003h[>5u[>4;2m", 5),
    // Pi, full screen: lines don't wrap, and key releases are reported
    ("[?1049h[?7l[?1003h[?2004h[>7u[>4;2m", "[?1049h[?7l[?1003h[?2004h[>7u[>4;2m", 7),
    // set on the main screen, which the alternate one doesn't share
    ("[>1u[?1049h", "[>1u[?1049h", 0),
    ("[>1u[?1049h[>7u[?1049l", "[>1u[?1049l", 1),
    ("[>1u[>3u[<u", "[>1u", 1),   // the inner program gave its flags back
    ("[>5u[<9u", "", 0),
    ("[>1u[=4;2u", "[>5u", 5), ("[>5u[=1;3u", "[>4u", 4), ("[>5u[=2u", "[>2u", 2),
    ("[>4;2m[>4m", "[>4;0m", 0),
    ("[?2026h", "", 0)   // a frame cut in two would freeze the screen
])
func aNewTerminalStartsInTheModesTheProgramSet(printed: String, restored: String, keyboard: Int) {
    func bytes(_ codes: String) -> Data { Data(codes.replacingOccurrences(of: "[", with: esc + "[").utf8) }
    var modes = TerminalModes()
    modes.read(bytes(printed))
    #expect(modes.restore == bytes(restored))
    #expect(modes.keyboardFlags == keyboard)
    var again = TerminalModes()
    again.read(modes.restore)
    #expect(again.restore == modes.restore)
}

/// The mouse passing over an agent and a key coming up aren't typing, and a click is neither.
@Test func theMouseAndReleasedKeysAreNotTyping() {
    let rows: [(String, TerminalReplies.Pointer?)] = [
        ("\(esc)[<35;10;5M", .passing), ("\(esc)[<64;10;5M\(esc)[<65;10;6M", .passing),   // a move, the wheel
        ("\(esc)[<0;10;5m", .passing), ("\(esc)[<32;10;5M", .passing),   // let go, a drag
        ("\(esc)[<0;10;5M", .click), ("\(esc)[<35;9;5M\(esc)[<0;10;5M", .click),
        ("\(esc)[97;1:3u", .passing), ("\(esc)[1;1:3B", .passing), ("\(esc)[3;1:3~", .passing),
        ("\(esc)[1089::97;1:3u", .passing),   // a non-Latin layout
        ("\(esc)[97;1:1u", nil), ("\(esc)[97;1:2u", nil), ("\(esc)[97u", nil), ("\(esc)[B", nil), ("\(esc)", nil),
        ("a", nil), ("\r", nil), ("\(esc)[<35;10;5Ma", nil)
    ]
    for (keys, pointer) in rows {
        #expect(TerminalReplies.pointer(Data(keys.utf8)) == pointer, "\(keys.debugDescription)")
    }
}

/// What Claude Code and Pi ask at start is answered in the order asked; a color is left to the window, and output that
/// asks nothing, or a question cut off at the end of a read, gets nothing.
@Test func anAgentsQuestionsAreAnsweredWithNoTerminalAttached() {
    let rows: [(output: String, answers: String)] = [
        ("\(esc)[>7u\(esc)[?u\(esc)[c\(esc)]11;?\u{07}", "\(esc)[?7u\(esc)[?62;22c"),   // Pi
        ("\(esc)[>0q\(esc)[?2026$p", "\(esc)P>|ghostty 1.3.2\(esc)\\\(esc)[?2026;2$y"),   // Claude Code
        ("hi\(esc)[0c\(esc)[>q", "\(esc)[?62;22c\(esc)P>|ghostty 1.3.2\(esc)\\"),
        ("\(esc)[?25l\(esc)[6n", "\(esc)[1;1R"),   // Muse
        ("\(esc)[1mhi\(esc)[0m\(esc)[>7u", ""),
        ("\(esc)[?2026h\(esc)[?202", ""),
        ("text\(esc)[", ""),
        ("text\(esc)", "")
    ]
    for (output, answers) in rows {
        let said = TerminalReplies.answers(to: Data(output.utf8), keyboard: 7, agent: true)
        #expect(String(bytes: said, encoding: .utf8) == answers, "\(output.debugDescription)")
    }
    // A chunk is often a slice of a bigger read, whose indices don't start at 0.
    let slice = Data("xx\(esc)[c".utf8).dropFirst(2)
    #expect(
        String(bytes: TerminalReplies.answers(to: slice, keyboard: 0, agent: true), encoding: .utf8) == "\(esc)[?62;22c"
    )
    // Where the cursor is in a terminal with text in it isn't known.
    #expect(TerminalReplies.answers(to: Data("\(esc)[6n".utf8), keyboard: 0, agent: false).isEmpty)
}
