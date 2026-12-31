import Foundation

/// The question an agent has open, read off its screen as it is drawn: for one that says only that it asks (Grok,
/// Antigravity, Copilot, Cursor, Crush, fx, Muse, Pi), asks before it says anything (its trust in the folder), or tells
/// the question and not its answers (Codex, Qwen Code: `ToldAsk`).
public struct AgentMenu: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        /// The answer's words, and what it says beside them.
        public var label: String, note = ""
        /// The key that picks it at once. nil: the cursor is moved to it.
        public var key: String?
        /// Whether the cursor, or the mark, is on it.
        public var marked = false
    }
    /// None for one that only its terminal answers.
    public var options: [Option]
    /// The question, when a line of it ends in one, and what else the dialog says.
    public var question: String?, words: [String] = []
    /// The command it asks about, as far as it is shown: `isCut` when there is more of it than that.
    public var command: String?, isCut = false
    /// Whether it is known to ask about something else than a command, whatever runs meanwhile.
    public var isNoCommand = false
    /// Whether an answer has more than its row holds: its words and what it means may run together, or are cut.
    public var runsOn = false
    /// Whether the keys go elsewhere on its screen until Tab is pressed (Grok, after Esc).
    public var isAway = false
    /// The key of its row for words of one's own (Grok), and whether that row takes them now.
    public var ownWords: String?, isTyping = false
    /// How many characters that row takes: of a longer text it drops the rest without a word.
    public var ownLimit = Int.max
    /// It is a question of the agent's own (Crush, fx, Muse), where a "No" is an answer and refuses nothing.
    public var isForm = false
    /// It is a sign-in (`StartupQuestion.signIn`), which only the terminal does: no `options`.
    public var isSignIn = false

    /// What clears the agent's field of it (Crush): the Esc that closes a dialog, or the click there that takes the
    /// keys from a program. nil for a question, which stays.
    public var wayOut: String?
    /// It is a program in a terminal of the agent's (Crush), which waits for the user of it. It gets every key.
    public var isProgram = false

    /// Whether only its terminal answers it. One with a row for words has an empty list of answers.
    public var isTerminals: Bool { isSignIn || options.isEmpty && ownWords == nil }
    /// One that only its terminal answers.
    public static func terminals(_ question: String) -> AgentMenu { .init(options: [], question: question) }

    /// What a card shows of the answers, which tells one dialog from the next.
    public var labels: [String] { options.map(\.label) }
    /// The digit beside each answer, "" for one without. nil where they count from 1, as Kelp does, or there are none:
    /// Grok's leaves out the one of an answer it doesn't offer.
    public var digits: [String]? {
        let digits = options.map { $0.key.flatMap { Int($0) }.map(String.init) ?? "" }
        return digits.allSatisfy(\.isEmpty) || digits == options.indices.map { "\($0 + 1)" } ? nil : digits
    }
    /// Whether `other` is the same question, wherever its cursor is: a glance later it may be about something else. A
    /// program may change its title.
    public func isSame(as other: AgentMenu) -> Bool {
        if isProgram, other.isProgram { return true }
        return (labels, question, command) == (other.labels, other.question, other.command) && words == other.words
            && isCut == other.isCut
    }
    /// An answer kept for this chat alone: Claude Code's "… during this session", Codex's "… for this command in this
    /// session" or "… for these files". "Don't ask again for npm test commands" is saved for good.
    public static let forThisChat = #"Yes\b.*(\b(during|in|for) this (session|conversation)|for these files)\b"#
    /// The answer "allow", "deny" or "session" stands for.
    public func option(for answer: String) -> Option? {
        switch answer {
        // The one for this time: "Yes, and don't ask again" is another answer.
        case "allow":
            options.first {
                $0.label.contains(
                    /^(Yes$|(Allow|Approve|Accept plan|Apply|Trust|Run|Start coding)\b(?!.*(always|session|…$)))/)
            }
                ?? options.first { $0.label.contains(Self.once) && !$0.label.hasSuffix("…") }
        case "deny": options.first { Self.isNo($0.label) && !$0.label.contains(/^Never\b|in the future/) }
        case "session": options.first { $0.label.range(of: "^" + Self.forThisChat, options: .regularExpression) != nil }
        default: options.first { $0.label == answer }
        }
    }
    /// Whether an answer is a no, to this time or for good, or leaves all as it is.
    public static func isNo(_ label: String) -> Bool {
        label.contains(/^(No|Never|Do not|Don't|Deny|Reject|Quit|Exit|Cancel|Abort|Leave)\b/)
    }
    /// Which of `labels` ↩ takes: the first, or the one that is marked at first, none at -1 (`marked`). Never a yes
    /// for more than this time, as Grok's "Always allow: git tag" is, nor an answer that is cut, which may be one: then
    /// the yes to this time, and none without one.
    public static func start(_ labels: [String], marked: Int? = nil) -> Int? {
        let lasting = /(?i)^(always|(yes|allow|approve|trust)\b.*\b(always|again|sessions?|future))\b|…$/
        let first = marked ?? 0
        guard labels.indices.contains(first) else { return nil }
        guard labels[first].contains(lasting) else { return first }
        let once = AgentMenu(options: labels.map { .init(label: $0) }).option(for: "allow")
        return once.flatMap { labels.firstIndex(of: $0.label) }
    }
}

extension AgentMenu {
    /// A "yes" that says itself it is for this time.
    private static var once: Regex<(Substring, Substring)> {
        /^Yes, (proceed|I trust|allow once|just this once|provide|restore previous mode|grant .* for this turn)\b/
    }

    /// Reads the last menu of `screen`, a line a row. nil without one whose answers can all be told. fx's and Hermes'
    /// are looked for on the screen of that `agent` alone: they are rules and signs, which may stand in any words. It
    /// is so many `columns` wide: Muse and fx say no "…" where its edge cuts an answer.
    public static func read(_ screen: String, of agent: String? = nil, columns: Int? = nil) -> AgentMenu? {
        found(on: screen, of: agent, columns: columns)?.menu
    }

    /// A menu with all that stands over its answers. `others`: how many of its `words` are the conversation's, which
    /// may stand over a dialog without a frame. nil when its question may be too.
    typealias Found = (menu: AgentMenu, above: String, others: Int?)

    static func found(on screen: String, of agent: String? = nil, columns: Int? = nil) -> Found? {
        let own = agent == "hermes" ? hermes(screen) : agent == "fx" ? fx(screen, columns) : nil
        if let menu = own ?? crush(screen) ?? plan(screen) { return (menu, "", 0) }
        let box = box(on: screen, columns)
        // Muse's keys work a moment after it asks, and only then its question is there. A "$" says what it will be.
        let screen = (box?.screen ?? screen)
            .replacing(/Approval request · keys active in a moment(?=\s+\$ )/, with: runs)
        guard !screen.contains("· keys active in a moment") else { return nil }
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false)
        let edge = agent == "muse" ? columns : nil
        let rows = lines.map { Row(whole(String($0), of: agent, columns)) }
        let width = box?.columns ?? columns ?? lines.map(\.count).max() ?? 0
        guard let found = rows.indices.reversed().lazy.compactMap({ group(at: $0, rows, width) }).first else {
            return nil
        }
        let first = found.rows[0].lowerBound
        let isNumbered = rows[first].words.contains(/^[❯›] +\d/) && !rows[first].isBoxed
        if isNumbered, StartupQuestion.inputBoxIsLast(on: screen) { return nil }
        var menu = AgentMenu(options: found.options)
        for (at, own) in found.rows.enumerated() where own.count == 1 {
            menu.options[at].label += cut(rows[own.lowerBound].text, edge)
        }
        menu.runsOn = found.rows.contains { $0.count > 1 } || menu.labels.contains { $0.hasSuffix("…") }
        let others = menu.readWords(above: first, rows, width)
        let below = rows[(first + menu.options.count)...]
        menu.isAway = below.contains { $0.text.contains(/Tab:(permission|question)\b/) }
        if below.contains(where: { $0.isHint && $0.words.contains("space toggle") }) {
            // Copilot's, of which several may be ticked: Return there sends only what is.
            menu.options = []
        } else if let own = menu.options.last, own.label.hasPrefix("Type your answer") || own.label.hasPrefix("❯") {
            (menu.ownWords, menu.isTyping) = (own.key, own.label.hasPrefix("❯"))
            menu.options.removeLast()
        } else if let own = menu.options.last, own.label.contains(/^(> |Type something\.)/) {
            // Qwen Code's is one of its numbers, and takes words while the cursor is on it.
            (menu.ownWords, menu.isTyping) = ("\(menu.options.count)", own.marked)
            menu.options.removeLast()
        } else if let own = menu.options.last, own.label.hasPrefix("Other (type your answer") {
            // Copilot's has no key: the cursor goes down to it, a row at a time.
            (menu.ownWords, menu.isTyping) = ("\u{1B}[B", own.marked)
            menu.options.removeLast()
        } else if let last = menu.options.last, last.label.hasPrefix("Tell Muse what to do instead") {
            // That one ends all its questions. Words for this one are a note on the answer over it, which its number
            // moves the cursor to and Tab opens.
            menu.options.removeLast()
            menu.isForm = true
            if let own = menu.options.indices.last, menu.options[own].label.hasPrefix("None of the above") {
                let isOpen = rows[first...].contains { $0.isNote }, isThere = menu.options[own].marked
                (menu.options[own].label, menu.options[own].note) = ("None of the above", "")
                menu.ownWords = isThere ? "\t" : isOpen ? nil : "\(own + 1)"
                (menu.isTyping, menu.ownLimit) = (isThere && isOpen, 500)
            }
        } else if menu.labels.suffix(2).elementsEqual(museSends) {
            // The page after Muse's questions: the answers given stand over these, each a row that opens it again.
            (menu.question, menu.words) = ("Review answers before submit", Array(menu.labels.dropLast(2)))
            menu.isForm = true
            menu.options.removeFirst(menu.words.count)
        } else if below.contains(where: { $0.words == "shift+tab to approve with this feedback" }) {
            // Claude Code's plan takes what to change in its last row, where the words stand in place of the row's own.
            (menu.ownWords, menu.isTyping) = ("\(menu.options.count)", menu.options.last?.marked == true)
            menu.options.removeLast()
        } else if menu.labels.contains(where: { $0.hasPrefix("Accept plan ") }) {
            menu.readCopilotsPlan()
        } else if menu.question?.hasPrefix("Would you like to ") == true {   // not an answer that ends in "(b)"
            menu.options = menu.options.map(\.withoutItsKey)
        } else if let own = menu.options.firstIndex(where: { $0.label.hasPrefix("Yes, and don't ask again for `") }) {
            menu.options[own].label.replace("`", with: "")   // Copilot's names the command as Markdown does
        }
        menu.readTrust()
        guard menu.labels.count != 1, Set(menu.labels).count == menu.labels.count else { return nil }
        return (menu, rows[..<first].map(\.words).joined(separator: "\n"), others)
    }

    /// One row of the screen without the frame it stands in.
    struct Row {
        /// The frame's mark at its start and where that is, if it has one.
        let frame: Int?
        /// Whether that is at its end too, which no message in a history has.
        let isBoxed: Bool
        let text: String
        private static let bars: Set<Character> = ["│", "┃", "║"], scrollBar: Set<Character> = ["│", "█"]

        init(_ raw: String) {
            var cells = Array(raw), frame: Int?, bar: Character?
            // A box in a box has a bar for each; a bar further in marks a command (`code`).
            if let first = cells.firstIndex(where: { $0 != " " }), Self.bars.contains(cells[first]) {
                (frame, bar, cells[first]) = (first, cells[first], " ")
            }
            isBoxed = bar != nil && cells.last { $0 != " " } == bar
            // At the edge of a screen that scrolls: Qwen Code's bar goes away after a moment.
            if frame == nil, cells.suffix(2).first == " ", cells.last.map(Self.scrollBar.contains) == true {
                cells.removeLast()
            }
            while let last = cells.last, last == " " || (frame != nil && Self.bars.contains(last)) {
                cells.removeLast()
            }
            (self.frame, text) = (frame, String(cells))
        }

        var words: String { text.trimmingCharacters(in: .whitespaces) }
        /// The title in a dialog's top line ("╭─ Drop goal? ───╮").
        var title: String? { text.wholeMatch(of: /\ *[╭┌] ?─+ (\S.*?) ─+ *[╮┐]?/).map { String($0.1) } }
        /// Only lines and corners, a logo drawn in dots, or nothing.
        var isRule: Bool {
            words.unicodeScalars.allSatisfy {
                (0x2500...0x259F).contains($0.value) || (0x2800...0x28FF).contains($0.value) || $0 == " "
            }
        }
        var indent: Int { text.prefix { $0 == " " }.count }
        /// Muse's row for words beside an answer.
        var isNote: Bool { words.hasPrefix("Note (optional): ") }
        /// Says what the keys do.
        var isHint: Bool {
            words.contains(/^(←|↑|↓|\W*[Uu]se arrow|[Ee]nter\b|[Ee]sc\b|Tab\b|tab to\b)|↑\/↓|(?i:enter to select)/)
        }

        /// The row as one of a menu's answers. `at` is where its number, key or words begin.
        fileprivate var answer: (option: Option, at: Int, kind: Kind)? {
            let row =
                /^( *)([❯›⟩▶>●→] +)?((\d{1,2})(?:[.)]| ) +|\[(\w)\] +|(\w) (?=[(\[]))?([(\[][●○•✓✔x ][)\]] +)?(\S.*)$/
            guard let found = text.wholeMatch(of: row)?.output else { return nil }
            let mark = found.7.map(String.init), pointed = found.2 != nil
            guard mark != nil || found.3 != nil || pointed else {
                // "Yes, proceed        y"
                guard let ends = text.wholeMatch(of: /\ +(\S.*?)\ {5,}([a-z0-9])/)?.output else { return nil }
                return (Option(label: String(ends.1), key: String(ends.2)), text.count, .ends)
            }
            // Two spaces part an answer from what it means.
            let parts = String(found.8).split(separator: /\ {2,}/, maxSplits: 1)
            let kind: Kind =
                mark != nil ? .marks : found.4 != nil ? .numbers : found.5 != nil ? .keys : .words
            let option = Option(
                label: parts.first.map(String.init) ?? "",
                note: parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "",
                key: kind == .numbers ? nil : (found.5 ?? found.6).map(String.init),
                marked: pointed || mark?.contains(/[●•✓✔x]/) == true)
            let at = found.1.count + (found.2?.count ?? 0) + (kind == .marks ? found.3?.count ?? 0 : 0)
            return (option, at, kind)
        }
    }
    /// What an answer begins with: a mark, a number, its key in brackets, or its words. `ends`: its key comes last.
    fileprivate enum Kind { case marks, numbers, keys, words, ends }

    /// The menu whose last answer begins in the row `index`, on a screen of that `width`, and the rows of each answer.
    /// A long one goes on in the next, as far in as its number or mark is, or further. Where the row above has no room
    /// for the next word it may also be as far in as the cursor: in Copilot's, Qwen Code's and Pi's own questions.
    private static func group(
        at index: Int, _ rows: [Row], _ width: Int
    ) -> (options: [Option], rows: [Range<Int>])? {
        guard let last = rows[index].answer ?? plain(rows[index]), last.option.label != "" else { return nil }
        let (at, kind) = (last.at, last.kind)
        func goesOn(_ row: Int) -> Bool {
            let (here, above) = (rows[row], rows[row - 1])
            if kind != .words, here.indent >= at { return true }
            return here.indent == at - 2 && above.text.count + 1 + here.words.prefix { $0 != " " }.count > width - 4
        }
        // Under the last number may stand what else can be done (Muse's).
        var end = index + 1
        while end < rows.count, !rows[end].isRule, !rows[end].isHint, !rows[end].isNote, rows[end].answer?.at != at,
            goesOn(end), kind != .numbers || rows[end].indent >= at
        { end += 1 }
        var options: [Option] = [], places: [Range<Int>] = [], pointers = 0
        var rest = rows[(index + 1)..<end].reversed().reduce("") { $1.words + gap($1.text, $0, wide: width) + $0 }
        var restAt = end > index + 1 ? rows[index + 1].indent : 0
        for row in stride(from: index, through: 0, by: -1) {
            guard !rows[row].isRule else { break }
            // Words alone are the answers the cursor isn't on.
            let answers = [rows[row].answer, plain(rows[row])].compactMap(\.self)
            if var option = answers.first(where: { $0.at == at && $0.kind == kind })?.option {
                rest = gap(rows[row].text, rest, wide: width) + rest
                // What an answer means goes on under itself.
                let note = option.note.isEmpty ? nil : rows[row].text.range(of: option.note, options: .backwards)
                if !rest.isEmpty, let note, rows[row].text[..<note.lowerBound].count <= restAt {
                    option.note += rest
                } else {
                    option.label += rest
                }
                rest = ""
                options.insert(option.withoutItsAside, at: 0)
                places.insert(row..<(places.first?.lowerBound ?? end), at: 0)
                pointers += option.marked ? 1 : 0
                if kind == .numbers, rows[row].words.contains(/^(\W\ +)?1(?:[.)]|\ )\ /) { break }   // the first one
            } else if row > 0, goesOn(row) {
                rest = rows[row].isNote ? "" : rows[row].words + gap(rows[row].text, rest, wide: width) + rest
                restAt = rows[row].indent
            } else {
                break
            }
        }
        // Over the first answer other words may stand as far in: the question. Of numbers there is a first one.
        guard options.count > 1, rest.isEmpty || kind != .numbers else { return nil }
        switch kind {
        case .marks:
            // One of several to tick is answered in the terminal; a row for words of one's own isn't an answer.
            guard !rows[index].text.contains(/\[[✓✔x\ ]\]\ /) else { return nil }
        case .numbers, .keys: guard pointers == 1 else { return nil }
        // So could words with a letter after them, but for the question over them.
        case .ends:
            let first = places[0].lowerBound
            guard rows[max(0, first - 8)..<first].contains(where: { $0.words.hasSuffix("?") }) else { return nil }
        // Words alone could be anything that was said, so the keys must be told right under them.
        case .words:
            guard pointers == 1,
                options.suffix(2).map(\.label) == museSends
                    || rows[end...].prefix(3).contains(where: \.isHint)
            else { return nil }
        }
        return (options, places)
    }

    private static func plain(_ row: Row) -> (option: Option, at: Int, kind: Kind)? {
        guard !row.isRule, !row.isHint, row.indent > 0 else { return nil }
        return (Option(label: row.words), row.indent, .words)
    }

    /// Reads what stands above the answers: up to the top of their frame, or as far as a line across the screen. Tells
    /// `Found.others`.
    private mutating func readWords(above first: Int, _ rows: [Row], _ width: Int) -> Int? {
        var code: [String] = [], said: [String] = [], isNew = true   // a new paragraph, counted from below
        var own: Int?, title: String?   // of `said` the dialog's: all in a frame, else those next to the answers
        let run = Self.run(above: first, rows)
        if let run { (code, isCut) = (run.lines, run.isCut) }
        for index in rows[..<first].indices.reversed().prefix(40 + (run?.rows.count ?? 0)) {
            let row = rows[index]
            if run?.rows.contains(index) == true {
                isNew = true
                continue
            }
            let isRule = row.isRule || row.words.hasPrefix("▔▔▔")   // Claude Code may have a word in it
            guard row.frame == rows[first].frame, !isRule || row.frame != nil || row.words.isEmpty else {
                if rows[first].frame != nil { (own, title) = (nil, row.title) }
                break
            }
            if isRule {
                isNew = true
                continue
            }
            let words = row.words
            let isGroks = words == Self.ofFolder[0]   // the head of its screen stands over its question
            if isGroks { said.insert(words, at: 0) }
            // The top of Codex's, which has no frame, of Copilot's, and of Muse's: a step, or the voice's rule.
            if isGroks || words.contains(/^(Question \d+\/\d+\b|◆ |── )/)
                || words == "Copilot needs information."
            {
                break
            }
            if let line = words.wholeMatch(of: /[│┆] ?(.*)/)?.1 {
                (code, isNew) = ([String(line)] + code, true)
            } else if words.hasPrefix("…") {
                (isCut, isNew) = (true, true)
            } else if !row.isHint {
                if isNew, !said.isEmpty, own == nil { own = said.count }
                let words = words.replacing(/\ *Ctrl\+F to expand$/, with: "").replacing(/^› +/, with: "")
                    .replacing(/\?:$/, with: "?")
                if !isNew, !words.contains(/[?…]$/), let next = said.first {
                    said[0] = words + Self.gap(row.text, next, wide: width) + next
                } else {
                    said.insert(words, at: 0)
                }
                isNew = false
            }
        }
        if code.isEmpty, Self.stopShort(said) { isCut = true }
        var others: Int? = said.count - (own ?? said.count)
        if let asked = said.lastIndex(where: { $0.hasSuffix("?") }) {
            question = said.remove(at: asked)
            if asked < others ?? 0 { others = nil }
        } else if let asked = said.lastIndex(where: { $0.contains(/^[^.?]+\?\ /) }),
            let mark = said[asked].firstIndex(of: "?")
        {
            // "Trust this folder? Codex can read, edit, and run files here, …"
            question = String(said[asked][...mark])
            if asked < others ?? 0 { others = nil }
            said[asked] = said[asked][mark...].dropFirst().trimmingCharacters(in: .whitespaces)
        } else if let title, title.hasSuffix("?") || labels.contains("No") {   // no "Allow tool: bash", with a Deny
            question = title
        } else {
            others = nil
        }
        // A link's name says nothing where its address isn't.
        words = said.map { $0.replacing(/\ *\bLearn more$/, with: "") }.filter { !$0.isEmpty }
        // A line that goes on in the next row ends in "·".
        let lines = code.reduce(into: "") { $0 += $1.hasSuffix("·") ? $1.dropLast() + " " : $1 + "\n" }
        command = code.isEmpty ? nil : lines.trimmingCharacters(in: .whitespacesAndNewlines)
        return others
    }
}
