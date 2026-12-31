import Core
import Foundation

// What a narrow window does to a dialog: an answer goes on in the next row, or is cut, and so is what is asked. The
// rest of that is where it isn't cut.

extension AgentMenu {
    /// What is told of it when the whole of what it asks about isn't known: that there is more, as a hook's words say
    /// (`Hooks.shownWhole`), and no answers.
    public var cutShort: AgentMenu {
        let asks = command.map { command in
            let input = JSONValue.object(["command": .string(command + "\n…")])
            return Hooks.permissionAsk(.object(["tool_name": "Bash", "tool_input": input]))
        }
        let short = question.map { $0.trimmingCharacters(in: ["?", "…", " "]) + " …?" }
        return AgentMenu(options: [], question: asks ?? short, isCut: true)
    }

    /// What Muse and fx ask before a command. A window less wide than that cuts it.
    static let runs = "Would you like to run the following command?"
    /// What Grok says of a folder that is new to it, cut in the same way.
    static let ofFolder = [
        "Do you trust the contents of this directory?", "Grok Build may run or modify contents in this directory,"
    ]

    /// All of the words that a window so many `columns` wide cut to `row`, if they are of those.
    static func whole(_ row: String, of agent: String?, _ columns: Int?) -> String {
        guard cut(row, columns) != "" else { return row }
        return (agent == "grok" ? ofFolder : agent == "muse" ? [runs] : []).first { $0.hasPrefix(row) } ?? row
    }

    /// "…" for a `row` that reaches the edge of a window so many `columns` wide, where Muse's and fx's words are cut
    /// without a sign. One cut at a space ends before it.
    static func cut(_ row: String, _ columns: Int?) -> String {
        row.count >= (columns ?? .max) - 1 && !row.hasSuffix("…") ? "…" : ""
    }

    /// What parts the words of a `row` from the `next` ones, which go on under it. Nothing within a word: one too long
    /// for a row goes on after its "-" or "/", or where the window ends, so many columns `wide`.
    static func gap(_ row: String, _ next: String, wide: Int) -> String {
        let last = row.split(separator: " ").last ?? "", first = next.prefix { $0 != " " }.count
        let start = row.prefixMatch(of: /[^\w\/]*(?:\d+[.)]\ +)?/)?.0.count ?? 0   // under it the next row begins
        let isFull = row.count > wide - 3 && last.contains(/\W/) && start + last.count + first > wide
        return next.isEmpty || isFull || row.contains(/\w[-\/]$/) ? "" : " "
    }

    /// Whether some of what is `said` stops short. That hides a part of what is asked about, as a command's missing
    /// rows do. Why Grok asks hides nothing.
    static func stopShort(_ said: [String]) -> Bool {
        said.contains { $0.contains(/…\W*$/) && !$0.hasPrefix("Auto-review blocked ") }
    }

    /// The menu with its question in the words of `report`, what the agent itself says it asks: its dialog has one row
    /// for it, and cuts it (Grok's).
    public func told(by report: String) -> AgentMenu {
        guard question == nil, command == nil, let cut = words.first, cut.hasSuffix("…"), !report.hasSuffix("…"),
            report.hasPrefix(cut.dropLast())
        else { return self }
        var menu = self
        (menu.question, menu.words) = (report, Array(words.dropFirst()))
        menu.isCut = Self.stopShort(menu.words)
        return menu
    }

    /// The menu with its answers in the words of the questions `asked`, which are open in the agent's own file.
    public func worded(by asked: () -> [SessionQuestion]) -> AgentMenu {
        guard runsOn, command == nil, isForm || ownWords != nil else { return self }
        let pages = asked().filter { page in
            !page.options.isEmpty && page.options.count <= options.count
                && zip(options, page.options).allSatisfy { shown, whole in
                    let (said, label) = (Self.flat(shown.label), Self.flat(whole.label))
                    return said.hasSuffix("…")
                        ? label.hasPrefix(said.dropLast()) : (said + Self.flat(shown.note)).hasPrefix(label)
                }
        }
        guard let page = pages.first(where: { $0.question == question }) ?? pages.last else { return self }
        var menu = self
        for (at, option) in page.options.enumerated() {
            (menu.options[at].label, menu.options[at].note) = (option.label, option.about)
        }
        return menu
    }
}

extension AgentMenu.Option {
    /// Without what a key does there, "No (Esc to stop)", or the key alone: "Yes, for this session (shift+tab)". The
    /// end of that may be cut off (Grok's).
    var withoutItsAside: Self {
        var option = self
        option.label = label.replacing(/\ \((Esc|shift\+tab|(Esc|type)\ to\ [^)]*)\)?$/, with: "")
        return option
    }
}
