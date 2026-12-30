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
    /// The answer "allow" or "deny" stands for.
    public func option(for answer: String) -> Option? {
        switch answer {
        // The one for this time: "Yes, and don't ask again" is another answer.
        case "allow":
            options.first {
                $0.label.contains(
                    /^(Yes$|(Allow|Approve|Accept plan|Apply|Trust|Run|Start coding)\b(?!.*(always|session)))/)
            }
                ?? options.first { $0.label.contains(Self.once) }
        case "deny": options.first { Self.isNo($0.label) && !$0.label.contains(/^Never\b|in the future/) }
        default: options.first { $0.label == answer }
        }
    }
    /// Whether an answer is a no, to this time or for good, or leaves all as it is.
    public static func isNo(_ label: String) -> Bool {
        label.contains(/^(No|Never|Do not|Don't|Deny|Reject|Quit|Exit|Cancel|Abort|Leave)\b/)
    }
    /// Which of `labels` ↩ takes: the first, or the one that is marked at first, none at -1 (`marked`). Never a yes
    /// for more than this time, as Grok's "Always allow: git tag" is: then the yes to this time, and none without one.
    public static func start(_ labels: [String], marked: Int? = nil) -> Int? {
        let lasting = /(?i)^(always|(yes|allow|approve|trust)\b.*\b(always|again|sessions?|future))\b/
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
    /// are looked for on the screen of that `agent` alone: they are rules and signs, which may stand in any words.
    public static func read(_ screen: String, of agent: String? = nil) -> AgentMenu? {
        found(on: screen, of: agent)?.menu
    }

    /// A menu with all that stands over its answers. `others`: how many of its `words` are the conversation's, which
    /// may stand over a dialog without a frame. nil when its question may be too.
    typealias Found = (menu: AgentMenu, above: String, others: Int?)

    static func found(on screen: String, of agent: String? = nil) -> Found? {
        let own = agent == "hermes" ? hermes(screen) : agent == "fx" ? fx(screen) : nil
        if let menu = own ?? crush(screen) ?? plan(screen) { return (menu, "", 0) }
        // Muse's keys work a moment after it asks, and only then its question is there. A "$" says what it will be.
        let screen = (box(on: screen) ?? screen)
            .replacing(/Approval request · keys active in a moment(?=\s+\$ )/, with: runs)
        guard !screen.contains("· keys active in a moment") else { return nil }
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false).map { Row(String($0)) }
        guard let found = rows.indices.reversed().lazy.compactMap({ group(at: $0, rows) }).first else { return nil }
        let top = rows[found.first], isNumbered = top.words.contains(/^[❯›] +\d/) && !top.isBoxed
        if isNumbered, StartupQuestion.inputBoxIsLast(on: screen) { return nil }
        var menu = AgentMenu(options: found.options)
        let others = menu.readWords(above: found.first, rows)
        let below = rows[(found.first + menu.options.count)...]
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
        } else if let last = menu.options.last, last.label == "Tell Muse what to do instead" {
            // That one ends all its questions. Words for this one are a note on the answer over it, which its number
            // moves the cursor to and Tab opens.
            menu.options.removeLast()
            menu.isForm = true
            if let own = menu.options.indices.last, menu.options[own].label == "None of the above" {
                let isOpen = rows[found.first...].contains { $0.isNote }, isThere = menu.options[own].marked
                menu.options[own].note = ""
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
        }
        let labels = menu.labels
        guard labels.count != 1, Set(labels).count == labels.count else { return nil }
        return (menu, rows[..<found.first].map(\.words).joined(separator: "\n"), others)
    }

    /// The words of `screen`, without frames and a scroll bar.
    static func words(on screen: String) -> String {
        screen.split(separator: "\n", omittingEmptySubsequences: false).map { Row(String($0)).words }
            .joined(separator: "\n")
    }

    /// One row of the screen without the frame it stands in.
    private struct Row {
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
            words.contains(/^(←|↑|↓|\W*[Uu]se arrow|[Ee]nter\b|[Ee]sc\b|Tab\b)|↑\/↓|(?i:enter to select)/)
        }

        /// The row as one of a menu's answers. `at` is where its number, key or words begin.
        var answer: (option: Option, at: Int, kind: Kind)? {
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
            var label = parts.first.map(String.init) ?? ""
            if let aside = label.range(of: #" \((Esc|(Esc|type) to [^)]*)\)$"#, options: .regularExpression) {
                label.removeSubrange(aside)
            }
            let kind: Kind =
                mark != nil ? .marks : found.4 != nil ? .numbers : found.5 != nil ? .keys : .words
            let option = Option(
                label: label, note: parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "",
                key: kind == .numbers ? nil : (found.5 ?? found.6).map(String.init),
                marked: pointed || mark?.contains(/[●•✓✔x]/) == true)
            let at = found.1.count + (found.2?.count ?? 0) + (kind == .marks ? found.3?.count ?? 0 : 0)
            return (option, at, kind)
        }
    }
    /// The answers of the page after Muse's questions, which tells the keys over them.
    private static let museSends = ["Submit answers", "Interrupt turn"]
    /// What an answer begins with: a mark, a number, its key in brackets, or its words. `ends`: its key comes last.
    private enum Kind { case marks, numbers, keys, words, ends }

    /// The menu whose last row `index` is.
    private static func group(at index: Int, _ rows: [Row]) -> (options: [Option], first: Int)? {
        guard let last = rows[index].answer ?? plain(rows[index]), last.option.label != "" else { return nil }
        var options: [Option] = [], first = index, at: Int?, kind = Kind.words, rest = "", pointers = 0
        var restAt = 0
        for row in stride(from: index, through: 0, by: -1) {
            guard !rows[row].isRule else { break }
            if let answer = rows[row].answer, at == nil || (answer.at == at && answer.kind == kind) {
                (at, kind, first) = (answer.at, answer.kind, row)
                var option = answer.option
                // What an answer means goes on under itself.
                let note = option.note.isEmpty ? nil : rows[row].text.range(of: option.note, options: .backwards)
                if !rest.isEmpty, let note, rows[row].text[..<note.lowerBound].count <= restAt {
                    option.note += " " + rest
                } else if !rest.isEmpty {
                    option.label += " " + rest
                }
                rest = ""
                options.insert(option, at: 0)
                pointers += option.marked ? 1 : 0
                if kind == .numbers, rows[row].words.contains(/^(\W\ +)?1(?:[.)]|\ )\ /) { break }   // the first one
            } else if let other = plain(rows[row]), at == nil || (kind == .words && other.at == at) {
                (at, first) = (other.at, row)   // words alone: the answers the cursor isn't on
                options.insert(other.option, at: 0)
            } else if kind == .numbers, let at, rows[row].indent >= at {
                // A long answer's next line.
                rest = rows[row].isNote ? "" : rows[row].words + (rest.isEmpty ? "" : " " + rest)
                restAt = rows[row].indent
            } else {
                break
            }
        }
        guard options.count > 1, rest.isEmpty else { return nil }
        switch kind {
        case .marks:
            // One of several to tick is answered in the terminal; a row for words of one's own isn't an answer.
            guard !rows[index].text.contains(/\[[✓✔x\ ]\]\ /) else { return nil }
        case .numbers, .keys: guard pointers == 1 else { return nil }
        // So could words with a letter after them, but for the question over them.
        case .ends:
            guard rows[max(0, first - 8)..<first].contains(where: { $0.words.hasSuffix("?") }) else { return nil }
        // Words alone could be anything that was said, so the keys must be told right under them.
        case .words:
            guard pointers == 1,
                options.suffix(2).map(\.label) == museSends
                    || rows[(index + 1)...].prefix(3).contains(where: \.isHint)
            else { return nil }
        }
        return (options, first)
    }

    private static let runs = "Would you like to run the following command?"

    /// The command Muse asks to run, as far as it is shown: after a "$", each of its next lines after a bar, and what
    /// the window's edge broke off set in under it.
    private static func run(above first: Int, _ rows: [Row]) -> (rows: Range<Int>, lines: [String], isCut: Bool)? {
        guard
            let title = rows[..<first].lastIndex(where: { $0.words == runs }),
            let start = rows[title..<first].firstIndex(where: { $0.words.hasPrefix("$ ") })
        else { return nil }
        var end = start + 1, lines = [String(rows[start].words.dropFirst(2))], isCut = false
        while end < first {
            let row = rows[end]
            if row.words.hasPrefix("… ") {
                isCut = true
            } else if row.frame == nil, row.indent <= rows[start].indent {
                break
            } else if row.frame != nil, !isCut {
                lines.append(String(row.text.dropFirst(4)))
            } else if !isCut {
                lines[lines.count - 1] += " " + row.words
            }
            end += 1
        }
        return (start..<end, lines, isCut)
    }

    private static func plain(_ row: Row) -> (option: Option, at: Int, kind: Kind)? {
        guard !row.isRule, !row.isHint, row.indent > 0 else { return nil }
        return (Option(label: row.words), row.indent, .words)
    }

    /// Reads what stands above the answers: up to the top of their frame, or as far as a line across the screen. Tells
    /// `Found.others`.
    private mutating func readWords(above first: Int, _ rows: [Row]) -> Int? {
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
            // The top of Codex's, which has no frame, of Copilot's, and of Muse's.
            if words.contains(/^(Question \d+\/\d+\b|◆ Request user input\b|── )/)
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
                if !isNew, !words.hasSuffix("?"), let next = said.first {
                    said[0] = words + " " + next
                } else {
                    said.insert(words, at: 0)
                }
                isNew = false
            }
        }
        // Words that stop short hide a part of what they ask about, as a command's missing rows do.
        if code.isEmpty, said.contains(where: { $0.contains(/…\W*$/) }) { isCut = true }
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
        words = said
        // A line that goes on in the next row ends in "·".
        let lines = code.reduce(into: "") { $0 += $1.hasSuffix("·") ? $1.dropLast() + " " : $1 + "\n" }
        command = code.isEmpty ? nil : lines.trimmingCharacters(in: .whitespacesAndNewlines)
        return others
    }
}
