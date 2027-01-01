import Core
import Foundation

// Hermes tells the terminal nothing, but the sign before its field says what it does, and what it asks is a box over
// the field. The words in both are in the user's language, so they are read by where they stand.

/// Where Hermes' field is on its screen.
struct HermesField {
    /// The line over it, and its first row: the sign, and what is typed.
    let line: Int, text: String

    /// nil on a screen half drawn: what Hermes prints goes over the field, which is taken away for that.
    init?(_ rows: [String]) {
        // Under the field is a line too, and then its status, a blank in. So are the pictures over what is typed.
        for line in rows.indices.reversed() where rows[line].hasPrefix("──") {
            let below = rows[(line + 1)...], text = below.prefix(2).first { !$0.hasPrefix(" ") }
            guard let text, !text.isEmpty, !text.hasPrefix("──"),
                // A small window has no other line there, and may be as wide as those of a message.
                rows[line] != Self.bar || below.dropFirst().first?.hasPrefix(" ☤") == true
            else { continue }
            (self.line, self.text) = (line, text)
            return
        }
        return nil
    }

    /// Each message, the user's and its own, stands between two of these.
    static let bar = String(repeating: "─", count: 40)

    /// The sign with a blank after it. At rest there is a "❯", or what the user has in its place.
    var sign: Character? { text.dropFirst().first.map { $0 == " " } ?? true ? text.first : nil }
}

extension ProgramStatus {
    /// The agents that say nothing of their state, and show it (`shown`).
    public static let showing: Set<String> = ["hermes"]

    /// What Hermes does, by its `screen`. nil while that is half drawn.
    public static func shown(on screen: String) -> Report? {
        guard let field = HermesField(screen.components(separatedBy: "\n")) else { return nil }
        let dots: ClosedRange<Character> = "\u{2801}"..."\u{28FF}"   // they turn while a command of its own runs
        switch field.sign {
        case "⚠": return Report(state: "blocked", kind: "permission", app: "Hermes")
        case "?", "✎", "⚙": return Report(state: "blocked", kind: "question", app: "Hermes")
        case "🔐", "🔑": return Report(state: "blocked", msg: ask("auth"), app: "Hermes")
        case "☤": return Report(state: "working", app: "Hermes")
        case let sign? where dots.contains(sign): return Report(state: "working", app: "Hermes")
        default: return Report(state: "idle", app: "Hermes")
        }
    }
}

extension AgentMenu {
    static func hermes(_ screen: String) -> AgentMenu? {
        let rows = screen.components(separatedBy: "\n")
        guard let field = HermesField(rows), let sign = field.sign, "⚠?✎".contains(sign) else { return nil }
        let end = rows[..<field.line].lastIndex { $0.hasPrefix("╰─") } ?? 0
        let top = rows[..<end].lastIndex { $0.hasPrefix("╭─") } ?? end
        let box = rows[top..<end].dropFirst().map { String($0.dropFirst(2).dropLast()).replacing(/\ +$/, with: "") }
        // One that isn't read is its terminal's.
        var menu = (sign == "⚠" ? permission(box) : question(box, isTyping: sign == "✎")) ?? AgentMenu(options: [])
        menu.isNoCommand = menu.command == nil
        return menu
    }

    /// Whether to run a command that may do harm, or one of Hermes' own that the user typed.
    private static func permission(_ box: [String]) -> AgentMenu? {
        // A box that a command printed may have its answers in the first row.
        guard let (places, options) = answers(box), places.lowerBound > 0, let title = box.first else { return nil }
        var menu = AgentMenu(options: options)
        menu.question = String(title.drop { !$0.isLetter && $0 != "/" })
        // Of a long command it shows the first rows, and "… (choose Show full command)" under them.
        let shown = box[1..<places.lowerBound].prefix { !$0.hasPrefix("…") }
        let rows = shown.drop(while: \.isEmpty).reversed().drop(while: \.isEmpty).reversed()
        if box[places.lowerBound].contains("[1]") {
            menu.words = [rows.joined(separator: " ")].filter { !$0.isEmpty }
            for (at, option) in options.enumerated() {   // "Cancel — keep the messages"
                let parts = option.label.split(separator: " — ", maxSplits: 1).map(String.init)
                (menu.options[at].label, menu.options[at].note) = (parts[0], parts.dropFirst().first ?? "")
            }
        } else {
            (menu.command, menu.isCut) = (rows.joined(separator: "\n"), shown.endIndex < places.lowerBound)
            menu.words = [box[places.upperBound...].filter { !$0.isEmpty }.joined(separator: " ")].filter {
                !$0.isEmpty
            }
            // Limit: in a language other than English it stands among the answers. It only opens the rest.
            menu.options.removeAll { $0.label == "Show full command" }
        }
        return menu
    }

    /// The one of its questions that is up. The others stand around it, each in its row.
    private static func question(_ box: [String], isTyping: Bool) -> AgentMenu? {
        guard let at = box.firstIndex(where: { $0.hasPrefix("▸ ") }) else { return nil }   // out of a low window
        var own = [String(box[at].dropFirst(2))] + box[(at + 1)...].prefix { $0.hasPrefix("  ") }
        let found = answers(own)
        if let found {
            own.removeSubrange(found.places.lowerBound...)
        } else {
            own.removeLast()   // how to give an answer
        }
        let words = own.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        var menu = AgentMenu(options: found?.options ?? [])
        menu.question = AskLine.short(words)
        menu.words = menu.question == words ? [] : [words]
        (menu.isForm, menu.isTyping) = (true, isTyping)
        // The last answer is one's own words.
        menu.ownWords = menu.options.popLast()?.key ?? (isTyping ? "\r" : nil)
        if box[at...].contains(where: { $0.contains(/^ {2}[❯\ ] \[[x\ ]\]\ /) }) {   // several to tick: its terminal's
            (menu.options, menu.ownWords) = ([], nil)
        }
        return menu
    }

    /// The answers in `box` and the rows they take. A digit picks one at once.
    private static func answers(_ box: [String]) -> (places: Range<Int>, options: [Option])? {
        let answer = /( *)([❯\ ])\ (?:\[[x\ ]\]\ )?\[?([\d\ ])[.\]]\ (\S.*)/
        // What stands over them may count, too.
        guard let marked = box.lastIndex(where: { $0.wholeMatch(of: answer)?.output.2 == "❯" }),
            let first = box[...marked].lastIndex(where: { $0.wholeMatch(of: answer)?.output.3 == "1" })
        else { return nil }
        let inset = String(repeating: " ", count: box[first].prefix { " ❯".contains($0) }.count + 2)
        var options: [Option] = [], end = first
        while end < box.count {
            if let own = box[end].wholeMatch(of: answer)?.output {
                let key = own.3 == " " ? nil : String(own.3)
                options.append(Option(label: String(own.4), key: key, marked: own.2 == "❯"))
            } else if box[end].hasPrefix(inset) {   // the rest of a long one
                options[options.count - 1].label += " " + box[end].trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
            end += 1
        }
        return (first..<end, options)
    }
}
