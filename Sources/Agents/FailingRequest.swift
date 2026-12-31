import Core
import Foundation
import os

/// The line of an agent's screen that says its request to the model failed and is sent again, which goes on for
/// minutes. No hook tells it, and the conversation has it only once the agent gives up.
public enum FailingRequest {
    /// The agents' own lines, of December 2026: `why`, how many `times` it failed by now (or which try is `next`), and
    /// in what time it is sent again (`wait`). One that is worded anew isn't found, and the chat says less. Each is
    /// looked for at its own place, where the agent draws neither its messages nor what a tool printed: those can be
    /// about such a line, or have one.
    private static let lines: [String: [NSRegularExpression]] = [
        // Its subagents' lines don't start at the edge. The first two tries, over in three seconds, have no reason.
        Session.claudeAgent: [
            #"^[·✢✳✶✻✽*] (?!API error ·)(?<why>\S(?:.|\n(?!\n))*?)\s·\sretrying"#
                + #"(?:…|\sin\s(?<wait>[\dhms ]+?))\s·\sattempt\s(?<times>\d+)/"#
        ],
        Session.codexAgent: [
            #"^• Reconnecting\.\.\. (?:(?<times>\d+)/\d+|waiting for network) \([^)\n]*\)"#
                + #"\n  └ (?<why>[^\n]+(?:\n    [^\n]+)*)"#
        ],
        "grok": [#"^ {2,4}[⠀-⣿] (?<why>[^|\n]+?) \| Retrying \(attempt (?<times>\d+)\)"#],
        // Without a network it asks for one every few seconds.
        "kilo": [kilos, underField + #" {3}[⬝■]{8} (?<why>\S.*?) \[waiting for network\]"#],
        // Limit: version 2 draws it among its messages, so one that begins with these very words is taken for it.
        "opencode": [
            #"^ {5}⚠ Retrying(?: in (?<wait>[\dhms ]+?))? · attempt (?<next>\d+)"#
                + #" · (?<why>(?:\S| (?! {2})|\n *(?=\S))+)"#,
            kilos   // its versions before 2, which Kilo is made from
        ],
        // In the line over its field (the last ❯), or alone there in its older look. The same words at the edge are
        // printed, and stay when that wait is over. A narrow window cuts the line, and it says why only when it gave
        // up.
        "hermes": [
            #"^(?:── \S| ) ⏳ (?<why>.+?)(?:,| —) retrying(?: automatically)?(?: in (?<wait>\d+s)\b)?"#
                + #"(?:.*\(attempt (?<times>\d+)/)?.*\n.*❯[^❯]*\z"#
        ],
        // Its messages begin with such a dot, too. It doesn't count. A short wait is told by no more than its light.
        "copilot": [underField + #" [○◎◉●] (?<why>[^·\n]+?), retrying · (?:[3-9]s|\d\ds|\d+m)"#]
    ].mapValues { patterns in
        patterns.compactMap { pattern in
            Logger.kelp("agents").attempt("reading the pattern of a failing request") {
                try NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
            }
        }
    }
    private static let underField = #"^ *[─╹].*\n"#   // the field's lower edge is over the line
    private static let kilos =
        underField + #" {3}[⬝■]{8} (?<why>\S.*?) \[retrying(?: in (?<wait>[\dhms ]+?))? attempt #(?<times>\d+)\]"#
    private static let part = HeldRegex(/(\d+)([hms])/)

    /// Whether what `agent` printed may have such a line in it. Claude Code leaves out a letter that stands there
    /// already. The next try can be a new digit in the line and no more, as OpenCode draws it.
    public static func mayStand(in printed: Data, of agent: String?) -> Bool {
        agent.flatMap { lines[$0] } != nil
            && ["etrying", "ttempt", "for network", "econnecting"].contains { printed.range(of: Data($0.utf8)) != nil }
    }

    /// What `agent`'s screen says of it. A request that failed once isn't told: the next try mostly gets through.
    public static func read(_ screen: String, of agent: String?, now: Date = Date()) -> ConversationEvent.Failing? {
        let whole = NSRange(screen.startIndex..., in: screen)
        for line in agent.flatMap({ lines[$0] }) ?? [] {
            guard let match = line.matches(in: screen, range: whole).last else { continue }
            func said(_ name: String) -> String? {
                guard line.pattern.contains("<\(name)>") else { return nil }
                return Range(match.range(withName: name), in: screen).map { String(screen[$0]) }
            }
            let times = said("times").flatMap(Int.init) ?? said("next").flatMap(Int.init).map { $0 - 1 }
            guard let why = said("why"), times ?? 2 > 1 else { return nil }
            return .init(
                why: why.split(whereSeparator: \.isWhitespace).joined(separator: " "),   // a narrow pane breaks it
                times: times, again: said("wait").map { now + seconds($0) })
        }
        return nil
    }

    private static func seconds(_ time: String) -> TimeInterval {
        time.matches(of: part.regex).reduce(0) { sum, part in
            sum + (TimeInterval(part.1) ?? 0) * (part.2 == "h" ? 3600 : part.2 == "m" ? 60 : 1)
        }
    }
}
