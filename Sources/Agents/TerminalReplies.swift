import Core
import Foundation

/// The conversation a TUI has with its terminal (Grok, Codex… ask "which terminal are you?", "what's your background?"),
/// kept apart from what the user types.
public enum TerminalReplies {
    // Latin-1 maps bytes 1:1, so regexes work on raw terminal bytes (split UTF-8 included) and convert back losslessly.
    private static let queries = try? NSRegularExpression(
        pattern: [
            #"\x1B\[[>=]?[0-9;]*c"#,   // device attributes
            #"\x1B\[>[0-9;]*q"#,   // XTVERSION
            #"\x1B\[\??[0-9;]*n"#,   // status / cursor position
            #"\x1B\[\?u"#,   // kitty keyboard flags
            #"\x1B\[\?4m"#,   // how modified keys are sent
            #"\x1B\[\??[0-9;]*\$p"#,   // DECRQM
            #"\x1B\[(?:1[1-9]|2[01])(?:;[0-9]*)*t"#,   // window size reports
            #"\x1B\][0-9]+(?:;[^\x07\x1B]*)?;\?(?:\x07|\x1B\\)"#,   // OSC color / clipboard queries
            #"\x1B\]52;[^\x07\x1B]*(?:\x07|\x1B\\)"#,   // OSC 52 copies, as a replay puts old text on the clipboard
            #"\x1BP[+$]q[^\x1B]*\x1B\\"#,   // XTGETTCAP, DECRQSS
            #"\x1B_G[^\x1B]*a=q[^\x1B]*\x1B\\"#,   // kitty graphics "can you show images?" (Claude Code at start)
            #"\x1B_25a1;s\x1B\\"#,   // "can you draw my own glyphs?" (oh-my-pi at start)
            #"\x1BZ"#
        ].joined(separator: "|"))
    private static let replies = try? NSRegularExpression(
        pattern: [
            #"\x1B\[[?>=]?[0-9;]*\$?[cRnyt]"#,   // attributes, cursor position, status, modes, window size
            #"\x1B\[\?[0-9;]*u"#,   // kitty keyboard flags (a key press has no "?")
            #"\x1B\[>4;[0-9]m"#,   // how it sends modified keys (Crush asks at start)
            #"\x1B\[[IO]"#,   // focus in / out
            #"\x1B\][0-9]+;[^\x07\x1B]*(?:\x07|\x1B\\)"#,   // OSC answers
            #"\x1BP[^\x1B]*\x1B\\"#,   // DCS answers (XTVERSION "ghostty 1.3…")
            #"\x1B_[^\x1B]*\x1B\\"#   // kitty graphics answers ("Gi=31;OK"), and glyphs' ("25a1;s;fmt=glyf"). Read as
            // keys, they made a launch prompt's Enter answer "trust this folder?" with No
        ].joined(separator: "|"))

    // What a program that asked for it hears beside key presses: the mouse (SGR, mode 1006: the button's code, then
    // where), and a key let go (the kitty keyboard protocol's event type 3, which Pi asks for).
    // swiftlint:disable:next force_try
    private static let passing = try! NSRegularExpression(
        pattern: #"\x1B\[(?:<([0-9]+);[0-9]+;[0-9]+([Mm])|[0-9:]+;[0-9]*:3(?:;[0-9:]*)?[u~A-Z])"#)

    /// What input says of the user beside typing. Claude Code and Pi hear every move of the mouse over them.
    public enum Pointer: Sendable {
        /// The mouse moved, scrolled or let go, or a key was let go: nothing was typed, pressed or answered.
        case passing
        /// A mouse button was pressed.
        case click
    }

    /// Returns what input made only of mouse reports and key releases says, or nil when anything in it is a key press.
    public static func pointer(_ data: Data) -> Pointer? {
        guard data.first == 0x1B, let text = String(data: data, encoding: .isoLatin1) else { return nil }
        let reports = passing.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard reports.reduce(0, { $0 + $1.range.length }) == data.count else { return nil }
        let clicked = reports.contains { report in
            guard let code = Range(report.range(at: 1), in: text).flatMap({ Int(text[$0]) }),
                let end = Range(report.range(at: 2), in: text)
            else { return false }
            return code & 0b110_0000 == 0 && text[end] == "M"   // 32 is a move, 64 the wheel
        }
        return clicked ? .click : .passing
    }

    /// What a terminal says to a program's questions in `output`, in the order asked, for a session no terminal is
    /// attached to. Without an answer, Pi takes ⇧Return for Return, and Claude Code draws without synchronized output,
    /// for as long as they run. Ghostty's answers, because a Ghostty shows the session later. `keyboard` is the kitty
    /// flags in effect after `output`, read only when asked for. Colors aren't answered: only the window knows them.
    /// `agent` is told that the cursor is at the top left. Muse asks before it draws, and waits 4 s in silence for the
    /// answer, which read as ready for its prompt, and the prompt was lost.
    /// Limit: a question cut in two by a read isn't heard, and an agent that asks for the cursor with text already on
    /// screen draws over it, as nothing here knows where the cursor is.
    public static func answers(to output: Data, keyboard: @autoclosure () -> Int, agent: Bool) -> Data {
        // Bytes, not a regex over a copy as text (8x faster): this runs on every chunk while no window is attached.
        var out = Data()
        output.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var at = 0
            while let esc = bytes[at...].firstIndex(of: 0x1B) {
                at = esc + 1
                let rest = UnsafeRawBufferPointer(rebasing: bytes[at...])
                guard rest.first == UInt8(ascii: "["),
                    let asked = questions.first(where: { rest.dropFirst().starts(with: $0) })
                else { continue }
                at += 1 + asked.count
                let answer =
                    switch String(decoding: asked, as: UTF8.self) {
                    case "?u": "\u{1B}[?\(keyboard())u"
                    case "?2026$p": "\u{1B}[?2026;2$y"
                    case ">q", ">0q": "\u{1B}P>|ghostty 1.3.2\u{1B}\\"
                    case "6n": agent ? "\u{1B}[1;1R" : ""
                    default: ProgramStatus.attributesReply
                    }
                out.append(contentsOf: answer.utf8)
            }
        }
        return out
    }
    /// What a program asks its terminal, after "ESC [": none starts another, so the first that matches is the one.
    private static let questions = ["c", "0c", ">q", ">0q", "?u", "?2026$p", "6n"].map { Array($0.utf8) }

    /// Returns history to replay into a new terminal, without the agent's old questions to its terminal. If they were
    /// answered again, the answers would reach the agent as typing (">|ghostty 1.3.2" in its prompt). The agent's old
    /// clipboard copies are removed too.
    /// The pattern is tried only where a question may begin: over all of a history, mostly colors, it took 25 to 60 ms
    /// for each terminal opened, with the session locked.
    public static func withoutQueries(_ data: Data) -> Data {
        guard let pattern = queries, let text = NSString(data: data, encoding: String.Encoding.isoLatin1.rawValue)
        else { return data }
        return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var out = Data(capacity: bytes.count), kept = 0, at = 0
            while let esc = bytes[at...].firstIndex(of: 0x1B) {
                at = esc + 1
                let rest = NSRange(location: esc, length: bytes.count - esc)
                guard mayAsk(bytes[at...]),
                    let found = pattern.firstMatch(in: text as String, options: .anchored, range: rest)
                else { continue }
                out.append(contentsOf: bytes[kept..<esc])
                at = esc + found.range.length
                kept = at
            }
            out.append(contentsOf: bytes[kept...])
            return out
        }
    }
    /// Whether what follows an ESC may be one of `queries`, by its first byte, or after "[" by the one that ends it.
    private static func mayAsk(_ rest: Slice<UnsafeRawBufferPointer>) -> Bool {
        guard rest.first == UInt8(ascii: "[") else { return rest.first.map("]P_Z".utf8.contains) ?? false }
        let asked = rest.dropFirst()
        guard let end = asked.first(where: { !(0x30...0x3F).contains($0) && $0 != UInt8(ascii: "$") }) else {
            return false
        }
        return "cqnpt".utf8.contains(end) || (asked.first == UInt8(ascii: "?") && "um".utf8.contains(end))
    }

    /// Whether input is made only of the terminal answering the agent, and not of the user doing anything.
    public static func isReply(_ data: Data) -> Bool {
        guard data.first == 0x1B, let pattern = replies, let text = String(data: data, encoding: .isoLatin1) else {
            return false
        }
        return pattern.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ""
        ).isEmpty
    }
}

extension TerminalReplies {
    // The keys a session reads (`LiveSession.isStopKey`, `movesInMenu`, `kittyKey`).
    // Made once, and only tried on an escape sequence: a literal is parsed again on every key (`HeldRegex`).
    public static let kittyStop = HeldRegex(/\x1B\[(27|([0-9]*:)*99;5)u/)
    public static let menuMoves = HeldRegex(/(?:\x1B(?:\[[0-9;]*|O)[A-DZ]|\t)+/)
    public static let kittyPress = HeldRegex(
        /\x1B\[([0-9]+)(?::[0-9]*)?(?::([0-9]+))?(?:;([0-9]+)(?::([0-9]+))?)?(?:;[0-9:]*)?u/)
}
