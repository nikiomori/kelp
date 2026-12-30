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
        guard let box = box(rows),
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
        menu.isNoCommand = kind != "Bash"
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

    /// The rows of its box without the frame, and without what the chat has beside it, or a terminal under it.
    private static func box(_ rows: [Substring]) -> [String]? {
        guard let top = rows.indices.dropFirst().last(where: { rows[$0].contains("│ Permission Required ") }),
            let edge = rows[top - 1].firstMatch(of: /╭(─{20,})╮/)?.output,
            let end = rows[top...].firstIndex(where: { $0.contains("╰\(edge.1)╯") })
        else { return nil }
        return rows[top..<end].map { row in
            let cells = Array(row), bars = cells.indices.filter { cells[$0] == "│" }
            // The text and the chat have bars too: its sides are the two furthest apart that fit its width.
            let sides = bars.flatMap { left in
                bars.filter { $0 > left && $0 - left < edge.0.count }.map { (left, $0) }
            }
            return sides.max { $0.1 - $0.0 < $1.1 - $1.0 }.map { String(cells[($0.0 + 1)..<$0.1]) } ?? ""
        }
    }
}

// Its own questions, a form in place of its field. It has a page for each, and one more to send them all.

extension AgentMenu {
    /// What Crush reports of every question, which its form says better.
    public static let crushsQuestion = "Questions need your input"

    /// The page of the form that is on `screen`. `asked` is what Crush's file says it asks, and what it says under each
    /// question: in the form only a colour tells where an answer ends and what it means begins.
    public static func crushsForm(
        on screen: String, asked: () -> [(question: SessionQuestion, about: String)]
    ) -> AgentMenu? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
        guard let top = rows.lastIndex(where: { $0.contains(/^\ *\?\ \ \S/) }),
            let hint = rows.last(where: { $0.contains(/\S/) })
        else { return nil }
        let asked = asked(), page = [rows[top].drop { $0 != "?" }.dropFirst()] + rows[(top + 1)...]
        // One may begin as another does.
        let one = asked.filter { show($0.question.question, page) }
            .max { $0.question.question.count < $1.question.question.count }
        var menu = AgentMenu(options: [])
        (menu.isForm, menu.isAway) = (true, hint.contains("tab answer"))
        if let one {
            menu.question = Hooks.asked(one.question.question)
            menu.words = [one.question.question, one.about].filter { !$0.isEmpty && $0 != menu.question }
            menu.options = one.question.options.map { Option(label: $0.label, note: $0.about) }
        }
        if let (at, yes, no) = buttons(page) {
            guard !asked.isEmpty, one != nil || yes == "Yup!" else { return nil }
            if one == nil {   // the last page, which sends what was answered
                let parts = page[..<at].map(own).split(whereSeparator: \.isEmpty).map(joined)
                (menu.question, menu.words) = (parts.first, parts.dropFirst().map { $0.replacing(" • ", with: "\n• ") })
            }
            // The keys it names for them, y and n, give the answer of the marked one (1.2.1): a click on the button
            // gives its own. Only a colour tells which is marked: as a page opens, No, and on the last one the yes.
            menu.options = [yes, no].map { label in
                Option(
                    label: String(label), key: click(label, of: page[at], at: top + at + 1),
                    marked: (label == no) == (yes == "Yes"))
            }
            return menu
        }
        guard let one else { return nil }
        if one.question.several { menu.options = [] }   // several to tick, which its terminal does
        // The cursor is a bar beside all of an answer, or beside the row for words of one's own under them. The one at
        // the other side, in a low window, scrolls.
        let marked = page.filter { $0.contains(/^\ {0,3}┃/) }.map { $0.drop { $0 == " " }.dropFirst() }
        guard !one.question.several, !marked.isEmpty else { return menu }
        let at = menu.options.indices.filter { show(menu.options[$0].label, marked) }
            .max { menu.options[$0].label.count < menu.options[$1].label.count }
        if let at { menu.options[at].marked = true }
        let isOwn = at == nil && (menu.options.isEmpty || own(marked[0]).hasPrefix(">"))
        // ↑ goes round from the first answer to that row.
        (menu.ownWords, menu.ownLimit) = (isOwn ? "\r" : "\u{1B}[A", menu.options.isEmpty ? 1000 : 500)
        menu.isTyping = isOwn && hint.contains("esc back")
        return menu
    }

    /// A click on `label`, which is in `row`, the `at`th from the top.
    private static func click(_ label: Substring, of row: Substring, at: Int) -> String {
        let place = "\(row.distance(from: row.startIndex, to: label.startIndex) + 1);\(at)"
        return "\u{1B}[<0;\(place)M\u{1B}[<0;\(place)m"
    }

    /// The row with the two buttons of `page`, and their words.
    private static func buttons(_ page: [Substring]) -> (at: Int, yes: Substring, no: Substring)? {
        for (at, row) in page.enumerated() {
            guard let found = row.wholeMatch(of: /\ +(Yes|Yup!)\ +(No|Not\ yet)(?:\ \ .*)?/) else { continue }
            return (at, found.1, found.2)
        }
        return nil
    }

    /// What a row has of the form. A wide window has a sidebar beside it, and a low one a scroll bar.
    private static func own(_ row: Substring) -> Substring {
        let words = row.drop { $0 == " " }
        guard row.count - words.count < 20 else { return "" }
        return words[..<(words.firstRange(of: "  ")?.lowerBound ?? words.endIndex)]
    }

    /// Whether `rows` begin with `text`, wrapped.
    private static func show(_ text: String, _ rows: [Substring]) -> Bool {
        var rest = text.filter { !$0.isWhitespace }[...]
        for row in rows {
            let left = rest.count
            for letter in own(row) where letter != " " {
                guard letter == rest.first else { break }   // the scroll bar
                rest.removeFirst()
            }
            if rest.isEmpty || rest.count == left { break }
        }
        return rest.isEmpty
    }
}

// What it asks without a word to its terminal: whether to build the plan it made and whether to keep the summary it
// shows, in place of its field at rest, and more for a command, in a dialog over the field.

extension AgentMenu {
    /// Its last button opens a field for words, with a question of its own, which takes so many characters.
    private struct AtRest {
        let question: String, buttons: [String], forWords: String, limit: Int
        /// What a row says of it.
        var told: String?
    }
    private static let asksAtRest = [
        AtRest(
            question: "Ready to start coding?", buttons: ["Start coding", "Code with YOLO", "Revise plan"],
            forWords: "What should change?", limit: 1000, told: PlanAsk.question),
        AtRest(
            question: "Keep this checkpoint?", buttons: ["Keep", "Discard", "Redo with notes"],
            forWords: "What should the next one do differently?", limit: 2000)
    ]

    /// What Crush asks on `screen` that it doesn't report. A permission right after another is among that: it reports
    /// that it waits, and waits still. One not known here is its terminal's. `atWork`: its turn isn't over, so it may
    /// wait for the user of a program.
    public static func crushs(untold screen: String, atWork: Bool = false) -> AgentMenu? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
        return crush(screen) ?? dialog(rows) ?? program(rows, atWork: atWork) ?? atRest(rows)
    }

    /// What gives the field on Crush's `screen` the keys again, which the user took to its chat, its sidebar or a
    /// terminal in it: a click there. In a narrow window ⌃D first closes the details, beside which the field has no
    /// cursor. nil while it asks something.
    /// Limit: in a window so low that a terminal covers the field there is none to click.
    public static func wayToCrushsField(on screen: String, atWork: Bool = false) -> String? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
        guard crushs(untold: screen, atWork: atWork) == nil else { return nil }
        let hasDetails = rows.contains { $0.contains(/CRUSH\ ╱.*ctrl\+d\ close\ *$/) }
        return hasDetails ? "\u{04}" : clickOnField(rows)
    }

    private static func clickOnField(_ rows: [Substring]) -> String? {
        guard let at = rows.lastIndex(where: { $0.contains(/^\ {0,2}:::/) }),
            let mark = rows[at].firstRange(of: ":::")
        else { return nil }
        return click(rows[at][mark], of: rows[at], at: at + 1)
    }

    /// Whether a program runs in a terminal on Crush's `screen`, its agent's to type in or the user's.
    public static func hasProgram(on screen: String) -> Bool { screen.contains(/●\ running\ +│/) }

    /// A program in a terminal of Crush's that is the user's to type in, by its command or the title it gives itself.
    /// Its agent waits until that ends or is handed back. Once the turn is over nothing waits for it, and the field can
    /// have the keys, but for a low window, where the terminal covers that.
    private static func program(_ rows: [Substring], atWork: Bool) -> AgentMenu? {
        let titles = zip(rows, rows.dropFirst()).compactMap { frame, row in
            frame.contains("╭─")
                ? row.firstMatch(of: /│\ (?:\$\ )?(\S.*?)\ +(?:user|private)\ (?:TUI\ )?●\ running\ +│/)?.1 : nil
        }
        let click = clickOnField(rows)
        guard let title = titles.last, atWork || click == nil else { return nil }
        // Where the field isn't shown, Tab goes on to the chat, and out of the whole window.
        return AgentMenu(options: [], question: String(title), wayOut: click ?? "\t", isProgram: true)
    }

    /// A dialog of its own over the field, which only its terminal answers, by its title: "/compact" opens two, one
    /// after the other. The menu of modes has its title in the frame, and what ⌃C asks has none. A permission is
    /// reported.
    private static func dialog(_ rows: [Substring]) -> AgentMenu? {
        let titles = zip(rows, rows.dropFirst()).compactMap { frame, row in
            row.firstMatch(of: /│\ +(Are\ you\ sure\ you\ want\ to\ quit\?)\ +│/)?.1
                ?? frame.firstMatch(of: /╭─\ (Mode|Set\ default)\ ─/)?.1
                ?? (frame.contains("╭─") ? row.firstMatch(of: /│\ (\S[^│╱]*?)\ ╱/)?.1 : nil)
        }
        guard let title = titles.last, title != "Permission Required" else { return nil }
        return AgentMenu(options: [], question: String(title), wayOut: "\u{1B}")
    }

    private static func atRest(_ rows: [Substring]) -> AgentMenu? {
        // The field, whose rows but the first begin with ":::", is still there under a "?" of the chat's.
        guard let top = rows.lastIndex(where: { $0.contains(/^\ *\?\ \ \S/) }),
            !rows[top...].contains(where: { $0.contains(/^\ *:::/) })
        else { return nil }
        let asks = joined(
            ([rows[top].drop { $0 != "?" }.dropFirst()] + rows[(top + 1)...]).map(own).prefix { !$0.isEmpty })
        guard let one = asksAtRest.first(where: { [$0.question, $0.forWords].contains(asks) }) else {
            return AgentMenu(options: [], question: asks)
        }
        var menu = AgentMenu(options: [], question: one.told ?? one.question)
        menu.isTyping = asks == one.forWords
        // Beside each other, or below in a narrow window. The keys may be in the chat, where the letters it names for
        // them do nothing: a click works all the same.
        let clicks = one.buttons.map { button in
            rows.indices[(top + 1)...].lazy.compactMap { at in
                rows[at].firstRange(of: button).map { click(rows[at][$0], of: rows[at], at: at + 1) }
            }.first
        }
        guard menu.isTyping || !clicks.contains(nil) else { return menu }   // a low window hides some
        menu.options = zip(one.buttons, clicks).dropLast().map { Option(label: $0, key: $1) }
        (menu.ownWords, menu.ownLimit) = (clicks.last.flatMap(\.self) ?? "\r", one.limit)
        return menu
    }
}

// How it stops.

extension AgentMenu {
    /// How many messages wait in a queue of Crush's own, by its `screen`: what was sent as it works, until its next
    /// step. nil when it shows none.
    public static func crushsQueue(on screen: String) -> Int? {
        screen.matches(of: /│\ ▶+\ (\d+)\ Queued\ │/).last.flatMap { Int($0.1) }
    }

    /// Whether Crush says on its `screen` that one more Esc stops its turn.
    public static func crushAsksAgain(on screen: String) -> Bool { screen.contains(/\ esc\ +press\ again\ to/) }
}
