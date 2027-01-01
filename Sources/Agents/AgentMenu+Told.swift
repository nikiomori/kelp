import Core
import Foundation

/// What an agent's hook tells of a question whose menu comes after the hook (`HookTransport.menuFollows`): all of it
/// but the answers, which only its screen has.
public struct ToldAsk: Codable, Equatable, Sendable {
    /// The question as its row has it, all of a command the row cuts, and why the agent asks.
    public let question: String, whole: String?, note: String?
    /// The agent's own questions, which its screen asks page by page.
    fileprivate var pages: [SessionQuestion] = []
    public var isForm: Bool { !pages.isEmpty }
    /// What the menu says it is about, one of these. Without spaces, because a line ends anywhere in a narrow window.
    fileprivate var names: [String] = []
    /// The command it asks to run, the same way.
    fileprivate var command: String?
    /// Whether its name comes last in the dialog, not in its title.
    fileprivate var standsLast: Bool { command != nil || isForm || question == PlanAsk.question }
    /// What Claude Code's own report calls its dialog (`isNamed`). nil for a tool whose words Kelp doesn't know.
    fileprivate var reported: String?

    public init?(_ notification: JSONValue) {
        guard notification["notification_type"]?.string == "permission_request" else { return nil }
        let tool = notification["tool_name"]?.string ?? "", input = notification["tool_input"]
        func text(_ key: String) -> String? { input?[key]?.string.flatMap { $0.isEmpty ? nil : $0 } }
        question = Hooks.permissionAsk(notification)
        whole = Hooks.asksWhole(notification)
        note = text("description")
        pages = Hooks.questions(notification) ?? []
        let patched = tool == "apply_patch" ? Hooks.patched(text("command") ?? "").map(\.file) : []
        let files = patched + ["file_path", "notebook_path"].compactMap(text)
        // Of a command too long for the window its first words are there, or its last.
        let run = patched.isEmpty ? text("command") : nil
        let command = run.map { [$0, String($0.prefix(80)), String($0.suffix(80))] }
        let inFolder = files.compactMap { file in
            notification["cwd"]?.string.flatMap { Paths.relative(file, to: $0) }
        }
        var said = (command ?? []) + files + inFolder + ["url", "query"].compactMap(text) + pages.map(\.question)
        if isForm { said.append(AgentMenu.sends) }
        if tool == PlanAsk.tool { said = ["Would you like to proceed?"] }
        if said.isEmpty { said = [note ?? tool.components(separatedBy: "__").last ?? tool] }
        names = said.map(AgentMenu.flat)
        self.command = run.map(AgentMenu.flat)
        reported = Self.report(of: tool, saying: text).map(Self.oneLine).map {
            $0.utf16.count > 800 ? Self.tooLong : $0
        }
    }

    /// What it reports in place of words longer than that.
    fileprivate static let tooLong = "permission prompt"

    /// Whether `words`, by which an agent reports the dialog on its screen (OSC 7501), are of this question. nil: they
    /// don't say, as of a tool whose words Kelp doesn't know.
    /// Limit: of a tool from an MCP server, a notebook, a skill and a search on the web they say no more than the tool.
    public func isNamed(by words: String) -> Bool? {
        let said = Self.oneLine(words)
        if isForm { return pages.contains { said.hasPrefix(Self.oneLine("answer: " + $0.question)) } }
        return reported.map { $0 == Self.tool(reported: said) ?? said }
    }
    /// The tool of an MCP server that `words` name. It has "_" for whatever in the server's name isn't a letter, a
    /// digit, "_" or "-".
    private static func tool(reported words: String) -> String? {
        words.wholeMatch(of: /approve (.+) - (.+) \(MCP\)/).map {
            "mcp__\($0.1.replacing(/[^A-Za-z0-9_-]/, with: "_"))__\($0.2)"
        }
    }
    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// What Claude Code (2.1.358) calls a tool in its reports, and what of the call it says after that.
    private static let reports: [(tool: String, name: String, says: String?)] = [
        ("Bash", "Bash", "command"), ("Read", "Read", "file_path"), ("Edit", "Update", "file_path"),
        ("MultiEdit", "Update", "file_path"), ("Write", "Write", "file_path"), ("WebFetch", "Fetch", "url"),
        ("WebSearch", "Web Search", nil), ("NotebookEdit", "Edit Notebook", nil), ("Skill", "Skill", nil),
        (PlanAsk.tool, "plan", nil)
    ]
    /// Its words for a call: the whole of it on one line, or the tool alone.
    private static func report(of tool: String, saying text: (String) -> String?) -> String? {
        if tool.hasPrefix("mcp__") { return tool }
        guard let report = reports.first(where: { $0.tool == tool }) else { return nil }
        guard let says = report.says else { return "approve " + report.name }
        return text(says).map { "approve \(report.name): \($0)" }
    }
    /// The call that `words` report, as a hook tells one. nil for any others.
    fileprivate static func call(reported words: String, in cwd: String) -> JSONValue? {
        let said = words.wholeMatch(of: /approve ([^:]+)(?:: (.+))?/)
        let name = said.map { String($0.1) }, about = said?.2.map { String($0) }
        let known = reports.first { $0.name == name && ($0.says == nil) == (about == nil) }
        guard let tool = tool(reported: words) ?? known?.tool else { return nil }
        let input = known?.says.flatMap { says in about.map { [says: JSONValue.string($0)] } } ?? [:]
        return .object([
            "notification_type": "permission_request", "tool_name": .string(tool), "tool_input": .object(input),
            "cwd": .string(cwd)
        ])
    }
}

extension ProgramStatus.Report {
    /// The question of a dialog that no hook tells, as a hook's would read, and all of a command that this cuts. What
    /// isn't known to be a permission stays in the agent's words.
    public func asks(in cwd: String) -> (summary: String, whole: String?) {
        let msg = msg == ToldAsk.tooLong ? nil : msg, call = msg.flatMap { ToldAsk.call(reported: $0, in: cwd) }
        let words = call.map(Hooks.permissionAsk) ?? msg.map(StartupQuestion.named)
        return (words ?? ProgramStatus.ask(kind) ?? "", call.flatMap(Hooks.asksWhole))
    }
}

extension AgentMenu {
    /// The words of `screen`, without frames and a scroll bar.
    static func words(on screen: String) -> String {
        screen.split(separator: "\n", omittingEmptySubsequences: false).map { Row(String($0)).words }
            .joined(separator: "\n")
    }

    /// What Qwen Code asks after the last page of its questions, under the answers given.
    fileprivate static let sends = "Ready to submit your answers?"
    static func flat(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    /// The menu on `screen` in the words its hook told, of all those that are open. An agent asks them in an order of
    /// its own, so it is the one the menu names: nil when it names none, or none is there. Nothing else of the screen
    /// is in it, which goes on changing.
    public static func read(_ screen: String, told: [ToldAsk], columns: Int? = nil) -> AgentMenu? {
        let found = found(on: screen, columns: columns)
        guard let ask = ask(told, over: found?.above ?? words(on: screen)) else { return nil }
        if ask.isForm { return page(ask.pages, found, on: screen) }
        guard var menu = found?.menu else { return nil }
        (menu.question, menu.words) = (ask.question, ask.note.map { [$0] } ?? [])
        (menu.command, menu.isCut) = (ask.whole, ask.whole == nil && !AskLine.isWhole(ask.question))
        menu.options = menu.options.map(\.withoutItsKey)
        return menu
    }

    private static func ask(_ told: [ToldAsk], over above: String) -> ToldAsk? {
        // The transcript over a dialog names other commands, and one may not be told (its hook failed). With the
        // dialog's top out of sight, only a question that is alone can be said to be its, and only by what stands
        // right over the answers.
        let own = own(above)
        guard own != nil || told.count == 1 && told[0].standsLast else { return nil }
        let shown = flat(own ?? above)
        let named = told.compactMap { ask in said(ask.names, of: ask.command, in: shown).map { (ask, $0) } }
        guard let last = named.max(by: { $0.1 < $1.1 }) else { return nil }
        return named.contains { $0.1 == last.1 && $0.0 != last.0 } ? nil : last.0
    }

    /// The rows of `above` that are the dialog's own, from its title on, as Codex and Qwen Code word it. nil when that
    /// isn't among them.
    private static func own(_ above: String) -> String? {
        let rows = above.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let title = /^(Would you like to |Do you want to approve |Question \d+\/\d+\b|\? )/
        return rows.lastIndex { $0.contains(title) }.map { rows[$0...].joined(separator: "\n") }
    }

    /// Where the one of `names` that `text` says last ends, the longest of several, and how long it is. A `command` is
    /// the last thing over the answers, but for Qwen Code's own words: one that goes on there is another.
    private static func said(_ names: [String], of command: String? = nil, in text: String) -> (String.Index, Int)? {
        let asks = command.flatMap { _ in text.range(of: "Allowexecutionof:", options: .backwards)?.lowerBound }
        let text = text[..<(asks ?? text.endIndex)]
        return names.compactMap { name in
            text.range(of: name, options: .backwards).flatMap {
                command?.contains(text[$0.lowerBound...]) == false ? nil : ($0.upperBound, name.count)
            }
        }
        .max { $0 < $1 }
    }

    /// The page of a form that is on the screen. One with several answers to tick has no answers here: it is the
    /// terminal's.
    private static func page(
        _ pages: [SessionQuestion], _ found: Found?, on screen: String
    ) -> AgentMenu? {
        if let found, found.menu.question == sends {
            var last = found.menu   // over it the answers given, each in its row
            last.words = found.above.split(separator: "\n").drop { $0 != "Your answers:" }.dropFirst().dropLast()
                .map(String.init)
            return last
        }
        let above = flat(found?.above ?? words(on: screen))
        let shown = pages.compactMap { page in said([flat(page.question)], in: above).map { (page, $0.0) } }
        guard let page = shown.max(by: { $0.1 < $1.1 })?.0 else { return nil }
        var menu = found?.menu ?? AgentMenu(options: [])
        let asked = AskLine.short(page.question)   // cut, as a row has it
        (menu.question, menu.words) = (asked, asked == page.question ? [] : [page.question])
        (menu.command, menu.isCut) = (nil, false)
        // On the screen an answer and what it means may run together.
        let isWhole = zip(menu.options, page.options).allSatisfy { flat($0.label).hasPrefix(flat($1.label)) }
        guard menu.options.isEmpty || menu.options.count >= page.options.count && isWhole else { return nil }
        for (index, option) in zip(menu.options.indices, page.options) {
            (menu.options[index].label, menu.options[index].note) = (option.label, option.about)
        }
        // Codex adds "None of the above", and takes words beside it.
        if menu.options.count > page.options.count, let other = menu.options.indices.last {
            menu.options[other].note = ""
            menu.ownWords = menu.options[other].marked ? "\t" : "\u{1B}[A"
            menu.isTyping = menu.options[other].marked && screen.contains("esc to clear notes")
        }
        return menu
    }
}

extension AgentMenu.Option {
    /// Codex and Muse say an answer's key after it: "Yes, proceed (y)". Codex names a command between backticks in one.
    var withoutItsKey: Self {
        guard let found = label.wholeMatch(of: /(.+) \((esc|[a-z])\)/) else { return self }
        var option = self
        option.label = String(found.1).replacing("`", with: "")
        option.key = found.2 == "esc" ? "\u{1B}" : String(found.2)
        return option
    }
}
