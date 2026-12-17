import Foundation

/// The terminal modes a program switched on or off (alternate screen, mouse reporting, bracketed paste, cursor keys,
/// how keys are sent), read from its output so that a terminal shown only the tail of that output starts in them.
/// Agents set them once, at start, so a terminal attached after the first megabyte scrolled its own scrollback instead
/// of sending the wheel to Codex, and sent Claude Code and Pi keys in an encoding they had turned off.
public struct TerminalModes: Sendable {
    /// Each mode's last setting, oldest first, because the mouse modes replace one another and the last one set wins.
    private var last: [(mode: Int, on: Bool)] = []
    /// The kitty keyboard flags pushed and not popped, for the main screen and for the alternate one: a terminal keeps
    /// them apart.
    private var keyboard: (main: [Int], alternate: [Int]) = ([], [])
    /// xterm's modifyOtherKeys, for a program in a terminal without the kitty protocol. nil until it's set.
    private var otherKeys: Int?
    // Synchronized output (2026) stays out, because if it were restored mid-frame, the screen would freeze until the
    // next frame ended it.
    private static let kept: Set<Int> = [
        1, 7, 9, 25, 47, 1000, 1002, 1003, 1004, 1005, 1006, 1007, 1015, 1016, 1047, 1049, 2004, 2027, 2031, 2048
    ]
    private static let alternateScreen: Set<Int> = [47, 1047, 1049]
    /// Modes on and off; the keyboard flags pushed (`>`), popped (`<`) and set (`=`); modifyOtherKeys.
    private static let set = try? NSRegularExpression(
        pattern: #"\x1B\[(?:\?([0-9;]+)([hl])|([><=])([0-9;]*)u|>4(?:;([0-9]*))?m)"#)
    /// As many pushes as a terminal keeps.
    private static let keyboardDepth = 8

    public init() {}

    public mutating func read(_ data: Data) {
        guard let re = Self.set, let text = String(data: data, encoding: .isoLatin1) else { return }
        for match in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            func group(_ index: Int) -> Substring? { Range(match.range(at: index), in: text).map { text[$0] } }
            if let modes = group(1), let hl = group(2) {
                for mode in modes.split(separator: ";").compactMap({ Int($0) }) where Self.kept.contains(mode) {
                    last.removeAll { $0.mode == mode }
                    last.append((mode, hl == "h"))
                }
            } else if let how = group(3) {
                let numbers = (group(4) ?? "").split(separator: ";").compactMap { Int($0) }
                if onAlternateScreen {
                    Self.change(&keyboard.alternate, how, numbers)
                } else {
                    Self.change(&keyboard.main, how, numbers)
                }
            } else {
                otherKeys = group(5).flatMap { Int($0) } ?? 0
            }
        }
    }

    private var onAlternateScreen: Bool { last.contains { Self.alternateScreen.contains($0.mode) && $0.on } }

    /// The kitty keyboard flags in effect, which answer a program that asks for them (`CSI ? u`).
    public var keyboardFlags: Int { (onAlternateScreen ? keyboard.alternate : keyboard.main).last ?? 0 }

    private static func change(_ stack: inout [Int], _ how: Substring, _ numbers: [Int]) {
        switch how {
        case ">": stack = (stack + [numbers.first ?? 0]).suffix(keyboardDepth)
        case "<": stack.removeLast(min(numbers.first ?? 1, stack.count))
        default:   // "=": these flags instead of the current ones (1), added to them (2) or taken from them (3)
            let flags = numbers.first ?? 0, now = stack.popLast() ?? 0
            switch numbers.dropFirst().first {
            case 2: stack.append(now | flags)
            case 3: stack.append(now & ~flags)
            default: stack.append(flags)
            }
        }
    }

    /// What puts a new terminal in these modes, sent ahead of the history.
    public var restore: Data {
        func pushed(_ stack: [Int]) -> String { stack.map { "\u{1B}[>\($0)u" }.joined() }
        // The main screen's keyboard flags go before the switch to the alternate one, which has its own.
        let modes = last.map { "\u{1B}[?\($0.mode)\($0.on ? "h" : "l")" }.joined()
        let keys = onAlternateScreen ? pushed(keyboard.alternate) : ""
        return Data((pushed(keyboard.main) + modes + keys + (otherKeys.map { "\u{1B}[>4;\($0)m" } ?? "")).utf8)
    }
}
