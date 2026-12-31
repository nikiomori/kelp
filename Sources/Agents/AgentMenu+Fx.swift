import Core
import Foundation

// fx's dialogs, which stand at the foot of its screen. A number picks its answer at once, wherever the cursor is, and
// in a question only a colour tells where that is. One that is cut and has no command is only its terminal's to answer.

extension AgentMenu {
    static func fx(_ screen: String, _ columns: Int?) -> AgentMenu? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let foot = rows.lastIndex(where: { !isBlank($0) }) else { return nil }
        let keys = rows[foot], above = rows[..<foot]
        guard var menu = keys.contains("enter answer") ? asked(above, keys) : permission(above, keys, columns) else {
            return nil
        }
        menu.isNoCommand = menu.command == nil
        return menu
    }

    private static func isBlank(_ row: String) -> Bool { row.allSatisfy { $0 == " " } }
    private static func isRule(_ row: String) -> Bool { row.contains(/^[─┄]{3,} *$/) }
    private static func words(_ row: some StringProtocol) -> String { row.trimmingCharacters(in: .whitespaces) }

    /// Whether it may run a command, change a file or do something else.
    private static func permission(_ rows: ArraySlice<String>, _ keys: String, _ columns: Int?) -> AgentMenu? {
        let title = /^ {2}(Permission needed · |(?<asker>Subagent .+ needs permission))/
        guard keys.contains("esc cancel"), let top = rows.lastIndex(where: { $0.contains(title) }),
            // A command may have such a row, too. Its answers come last.
            let first = rows[top...].lastIndex(where: { $0.contains(/^ {2}[❯ ] 1[. ]\ /) })
        else { return nil }
        let options = rows[first...].prefix { !isBlank($0) && !isRule($0) }.compactMap { row in
            row.wholeMatch(of: /^ {2}([❯ ]) (\d)[. ] +(\S.*?) *$/).map {
                Option(label: $0.3 + cut(row, columns), key: String($0.2), marked: $0.1 == "❯")
            }
        }
        guard options.count > 1 else { return nil }
        var menu = AgentMenu(options: options), said = rows[(top + 1)..<first]
        if let start = said.firstIndex(where: { $0.hasPrefix("  $ ") }) {
            var lines = said[start...].map { $0.dropFirst(4) }
            if lines[0].hasPrefix("# runs in ") { lines.removeFirst() }   // where, in fx's words
            menu.command = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            // One too long for its window scrolls, which a narrow window has no room to say.
            menu.isCut = keys.contains("scroll") || !keys.contains("options")
            said = said[..<start]
        } else if keys.contains("scroll"), rows[top].contains(/\ Command *$/) {
            menu.isCut = true   // its start is out of sight
        }
        menu.words = said.filter { !isBlank($0) }.map {
            runs.hasPrefix(words($0)) ? runs : words($0).replacing("  ·  ", with: " · ") + cut($0, columns)
        }
        guard !menu.words.isEmpty else { return nil }
        let asked = menu.words.removeFirst()
        menu.question =
            asked.wholeMatch(of: /(.+) · A[^·]*[?…]/).map { change in
                let tool = rows[top].contains(/\ Write\b/) ? "Write" : "Edit"
                let input = JSONValue.object(["file_path": .string(String(change.1))])
                return Hooks.permissionAsk(.object(["tool_name": .string(tool), "tool_input": input]))
            } ?? asked
        if let asker = rows[top].firstMatch(of: title)?.asker { menu.words.insert(String(asker), at: 0) }
        return menu
    }

    /// A question of its own. What an answer means stands beside it, or under it in a narrow window.
    private static func asked(_ rows: ArraySlice<String>, _ keys: String) -> AgentMenu? {
        guard let end = rows.lastIndex(where: isRule), let top = rows[..<end].lastIndex(where: isRule),
            let first = rows[top..<end].lastIndex(where: { $0.hasPrefix("    1) ") })
        else { return nil }
        let answers = rows[first..<end].filter { !isBlank($0) }
        let column = answers.lazy.compactMap { row in
            row.dropFirst(7).prefixMatch(of: /.*?\S {2,}(?=\S)/)?.output.count
        }.first
        var menu = AgentMenu(options: [])
        for row in answers {
            let number = "\(menu.options.count + 1)", text = row.dropFirst(7)
            if row.hasPrefix("    \(number))") {
                let (label, note) = halves(text, at: column)
                menu.options.append(Option(label: label, note: note, key: number))
            } else if row.hasPrefix("       "), let last = menu.options.indices.last {
                // It goes on. In a narrow window that is its meaning, as few labels are so long.
                let (label, note) = halves(text, at: column ?? 0)
                menu.options[last].label = words(menu.options[last].label + " " + label)
                menu.options[last].note = words(menu.options[last].note + " " + note)
            } else {
                menu.isCut = true   // "↓ 2 more": some are out of sight
            }
        }
        (menu.isForm, menu.runsOn) = (true, answers.count > menu.options.count)
        // The last takes words of one's own, which then stand there. Meanwhile the keys are others, or have no room
        // to say those of the answers, which take less of it.
        let own = menu.options.removeLast(), counter = words(keys.components(separatedBy: "esc cancel").last ?? "")
        let room = words(rows[end]).count - (counter.isEmpty ? 0 : counter.count + 2)
        let more = counter.contains(/\d(\ of\ |\/)\d+$/) ? "tab questions · " : ""
        if keys.contains("options") || "↑↓ options · \(more)enter answer · esc cancel".count <= room {
            (menu.ownWords, menu.isTyping) = (own.key, keys.contains("shift+") || !keys.contains("options"))
        }
        menu.words = rows[(top + 1)..<first].split(whereSeparator: isBlank).map {
            $0.map(words).joined(separator: " ")
        }
        guard !menu.options.isEmpty, Set(menu.labels).count == menu.labels.count, !menu.words.isEmpty else {
            return nil
        }
        menu.isCut = menu.isCut || menu.words.contains { $0.hasSuffix("…") }
        menu.question = menu.words.remove(at: menu.words.lastIndex { $0.hasSuffix("?") } ?? 0)
        return menu
    }

    /// The label in `text` and what it means, which begins after a gap, or in `column` when the label fills its own.
    private static func halves(_ text: Substring, at column: Int?) -> (String, String) {
        let gap = text.firstRange(of: /\ {2,}(?=\S)/)?.upperBound
        let at = gap ?? column.flatMap { text.index(text.startIndex, offsetBy: $0, limitedBy: text.endIndex) }
        return (words(text[..<(at ?? text.endIndex)]), words(text[(at ?? text.endIndex)...]))
    }
}
