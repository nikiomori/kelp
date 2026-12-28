import Core
import Foundation

// Crush's dialogs. Their answers stand beside each other, and only a colour tells which one the cursor is on, but each
// also takes a letter, wherever the cursor is.

extension AgentMenu {
    /// What Crush reports of every permission, which its dialog says better.
    public static let crushsReport = "Permission required"

    static func crush(_ screen: String) -> AgentMenu? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
        return permission(rows) ?? newFolder(rows)
    }

    /// Its permission, a box over the chat: what would run, on which file or page, and its answers.
    private static func permission(_ rows: [Substring]) -> AgentMenu? {
        guard let box = box(rows), box.first?.hasPrefix(" Permission Required") == true,
            let top = box.firstIndex(where: { $0.hasPrefix(" Tool ") }),
            let hint = box.lastIndex(where: { $0.hasPrefix(" ←/→") }), top < hint,
            // Below each other in a narrow window, where a long name takes two rows.
            let (answers, forSession) = (top..<hint).reversed().lazy.compactMap({ row in
                joined(box[row..<hint]).wholeMatch(of: /Allow (Allow (?:.+ )?for Session) Deny/).map {
                    (row, String($0.1))
                }
            }).first
        else { return nil }

        // "Tool bash", "Path .", and a long one's next rows, further in.
        let blank = box[top..<answers].firstIndex { $0.allSatisfy { $0 == " " } } ?? answers
        var fields: [(name: String, text: String)] = []
        for row in box[top..<blank] {
            if let field = row.wholeMatch(of: /\ ([A-Z]\w+)\ (.*?)\ */)?.output {
                fields.append((String(field.1), String(field.2)))
            } else if !fields.isEmpty {
                fields[fields.count - 1].text += " " + joined([row])
            }
        }
        func field(_ names: String...) -> String? { fields.first { names.contains($0.name) }?.text }

        // Text longer than the box has a scroll bar.
        let bar = /\ [┃│]\ *$/
        let body = box[blank..<answers].map { joined([$0.replacing(bar, with: "")]) }.filter { !$0.isEmpty }
        let tool = field("Tool") ?? "", kind = kinds[tool] ?? tool
        var menu = AgentMenu(options: [
            Option(label: "Allow", key: "a"), Option(label: forSession, key: "s"), Option(label: "Deny", key: "d")
        ])
        menu.words = box[1..<top].map { joined([$0]) }.filter { !$0.isEmpty }   // why it may be dangerous
        switch kind {
        case "Bash":
            // Where it is cut can't always be told, so the whole of it is taken from the chat's own file.
            (menu.command, menu.isCut) = (body.joined(separator: "\n"), true)
            menu.question = field("Desc")
            if let path = field("Path"), path != "." { menu.words.append(path) }
        case "Edit", "Write": break   // the change is shown from the chat's own file
        default:
            menu.words += kind == "WebFetch" ? [body.joined()] : body
            menu.isCut = box[blank..<answers].contains { $0.contains(bar) }
        }
        let input = ["file_path": field("File", "Directory"), "url": body.joined(), "details": field("URL")]
            .compactMapValues { $0.map(JSONValue.string) }
        menu.question =
            menu.question ?? Hooks.permissionAsk(.object(["tool_name": .string(kind), "tool_input": .object(input)]))
        return menu
    }

    private static let kinds = [
        "bash": "Bash", "write": "Write", "edit": "Edit", "multiedit": "Edit", "replace_symbol": "Edit",
        "view": "Read", "ls": "Read", "fetch": "WebFetch"
    ]

    /// Its question in a folder new to it, on a screen of its own.
    private static func newFolder(_ rows: [Substring]) -> AgentMenu? {
        guard let answers = rows.lastIndex(where: { $0.wholeMatch(of: /\ *Yep!\ +Nope\ */) != nil }),
            let top = rows[..<answers].lastIndex(where: {
                $0.contains("Would you like to initialize") && $0.contains("project?")
            })
        else { return nil }
        var menu = AgentMenu(options: [Option(label: "Yep!", key: "y"), Option(label: "Nope", key: "n")])
        menu.question = joined(rows[top...top])
        // What it does then. The rest names the folder, and a key of the terminal's.
        menu.words = rows[(top + 1)..<answers].split { $0.allSatisfy { $0 == " " } }.map(joined)
            .filter { $0.hasPrefix("When ") }
        return menu
    }

    /// The rows' words, with a space between any two.
    private static func joined(_ rows: some Sequence<some StringProtocol>) -> String {
        rows.flatMap { $0.split(separator: " ") }.joined(separator: " ")
    }

    /// The rows of the last box on the screen without its frame, and without what the chat has beside it.
    private static func box(_ rows: [Substring]) -> [String]? {
        guard let end = rows.lastIndex(where: { $0.contains(/╰─{20,}╯/) }),
            let edge = rows[end].firstMatch(of: /╰(─{20,})╯/)?.output,
            let start = rows[..<end].lastIndex(where: { $0.contains("╭\(edge.1)╮") })
        else { return nil }
        return rows[(start + 1)..<end].map { row in
            let cells = Array(row), bars = cells.indices.filter { cells[$0] == "│" }
            // The text and the chat have bars too: its sides are the two furthest apart that fit its width.
            let sides = bars.flatMap { left in
                bars.filter { $0 > left && $0 - left < edge.0.count }.map { (left, $0) }
            }
            return sides.max { $0.1 - $0.0 < $1.1 - $1.0 }.map { String(cells[($0.0 + 1)..<$0.1]) } ?? ""
        }
    }
}
