import Foundation
import Testing

@testable import Agents

/// An answer with everything in it, as each agent draws it: recorded from the program itself, with a stand-in model.
/// `␛` stands for the escape character.
private func recorded(_ agent: String) throws -> String {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Screens/\(agent).txt")
    return try String(contentsOf: file, encoding: .utf8).replacing("␛", with: "\u{1B}").replacing("\n", with: "\r\n")
}

/// What was said comes back as Markdown, as near as a screen has it: Grok draws headings of any size alike, Codex has
/// blank rows between a list's items, and only fx says which language its code is in.
@Test(arguments: ["codex", "grok", "copilot", "fx", "muse"])
func anAnswerIsReadAsTheMarkdownItWasDrawnFrom(agent: String) throws {
    var words = DrawnWords(agent)
    words.read(try recorded(agent), columns: 90)
    let text = try #require(words.texts.last)
    func has(_ part: String) { #expect(text.contains(part), "\(part)\n— isn't in —\n\(text)") }
    #expect(
        text.hasPrefix(agent == "grok" ? "## Uploads that survive\n\nThe queue" : "# Uploads that survive\n\nThe queue")
    )
    // The phrase the window's edge broke is one again.
    #expect(text.replacing("\n", with: " ").contains("**A slot is freed too early**, and `retry()` runs *twice*."))
    has("\n\n````\n$ make test\nok   1 a file goes up\nFAIL 2 a dropped file comes back\n````\n\n")
    has("- [x] Read the queue\n")
    has(agent == "copilot" ? "- Change `retry()`\n" : "- [ ] Change `retry()`\n")   // Copilot draws it as any item
    has("\n\n---\n\n")
    has((agent == "grok" ? "##" : "###") + " Order of work\n\n1. The queue\n    - `insert(at:)` puts the file back")
    has("\n    - the slot goes last\n")
    has("\n2. The disk\n")
    // Copilot draws code in a table as any words.
    let file = agent == "copilot" ? "UploadStore.swift" : "`UploadStore.swift`"
    has("\n\n| File | Why |\n| --- | --- |\n")
    has("\n| \(file) | A restart loses the queue |\n\n")
    has("\n\n> A server may close the connection at any time.\n\n")
    has("See [the short note](https://example.com/note).")
    has(
        "````\(agent == "fx" ? "swift" : "")\nfunc retry(_ file: File) {\n    // the slot goes last\n    queue.insert(file, at: 0)\n}\n````"
    )
}

// Short screens of the five, with what each has around a message.
func style(_ codes: String, _ text: String) -> String { "\u{1B}[0m\u{1B}[\(codes)m\(text)\u{1B}[0m" }
private func faint(_ text: String) -> String { style("2", text) }
func bold(_ text: String) -> String { style("1", text) }
/// Muse's colours: of its words, of what it marks in bold and as code, of signs, and of what it says beside.
let museInk = "38;2;204;211;219", museBold = "1m\u{1B}[38;2;234;237;241", museCode = "38;2;102;223;210"
let museSign = "38;2;103;108;116", museGrey = "38;2;138;144;152"
/// fx's: of its field's bar and of code in a line, and of what it says beside.
let fxCode = "38;5;255", fxGrey = "38;5;245"
func screen(_ agent: String, _ rows: [String]) -> String {
    let field =
        switch agent {
        case "grok": ["", "    ⠹ Working…", "", "  ╭──────", "  │ ❯"]
        case "copilot": ["", " ~/uploads [⎇ main]", "╻▄▄▄▄▄▄", "┃ ❯"]
        case "fx":
            [
                "", " \(style("38;5;252", " Generating (9s)"))\(style(fxGrey, " (↑5 ↓27)"))", "", style(fxCode, "┃"),
                "",
                style(fxGrey, "ask · model")
            ]
        case "muse":
            [
                "", style(museSign, "── ") + style(museGrey, "Voice input (⌥ + v to start)"), "❯ ", "──────",
                "  model\(style(museGrey, " · "))~/uploads"
            ]
        default: ["", "──────", "› Ask Codex to do anything", "──────"]
        }
    return ([""] + rows + field).joined(separator: "\r\n")
}
/// A message's rows as the agent sets them in.
func message(_ agent: String, _ rows: [String], first: Bool = true) -> [String] {
    rows.enumerated().map { index, row in
        switch agent {
        case "grok": "     " + row + (first && index == 0 ? "      10:00" : "")
        case "copilot": " " + row
        case "fx": "  " + row
        case "muse":
            (first && index == 0 ? style("1m\u{1B}[" + museInk, "◆ ") : "  ")
                + (row.contains("\u{1B}") ? row : style(museInk, row))
        default: (first && index == 0 ? faint("• ") : "  ") + row
        }
    }
}

/// The last thing before a message: what Copilot's and fx's stand under.
func step(_ agent: String) -> [String] {
    ["copilot": [" ● Read the queue", ""], "fx": [style(fxCode, "●") + style(fxGrey, " Read queue.swift ✓"), ""]][agent]
        ?? []
}

/// `text` as rows of at most `width` characters.
private func rows(_ text: String, _ width: Int) -> [String] {
    text.split(separator: " ").reduce(into: []) { rows, word in
        if let last = rows.last, last.count + 1 + word.count <= width {
            rows[rows.count - 1] += " " + word
        } else {
            rows.append(String(word))
        }
    }
}

/// A message is followed as it is drawn: it grows, its first rows scroll away, a window of another width breaks it
/// elsewhere, and the next one comes after it.
@Test(arguments: ["codex", "grok", "copilot", "fx", "muse"])
func aMessageIsFollowedAsItGrows(agent: String) {
    var words = DrawnWords(agent, after: screen(agent, step(agent) + message(agent, ["An old answer."])), columns: 46)
    func see(_ text: String, _ width: Int = 44, hidden: Int = 0) -> [String] {
        let seen = message(agent, Array(rows(text, width).dropFirst(hidden)), first: hidden == 0)
        words.read(screen(agent, (hidden == 0 ? step(agent) : []) + seen), columns: width + 2)
        return words.texts.map { $0.replacing("\n", with: " ") }
    }
    let text =
        "The queue forgets a file whose connection drops, so the order of the files is lost. Now the slot is freed "
        + "after the file is back, and the tests pass again. A restart loses nothing."
    #expect(see("An old answer.").isEmpty)
    #expect(see("The queue") == ["The queue"])
    let half = String(text.prefix(99))
    #expect(see(half) == [half])
    #expect(see("The queue forgets a file") == [half])   // it is being drawn anew
    for (width, hidden) in [(44, 2), (60, 1), (30, 3), (30, 0), (70, 2)] {
        #expect(see(text, width, hidden: hidden) == [text], "\(width) wide, \(hidden) rows scrolled away")
        #expect(see(String(text.dropLast(9)), width, hidden: hidden) == [text])   // its last words are drawn anew
    }
    #expect(see("The queue is short.") == [text, "The queue is short."])
    #expect(see("Nobody looked as this one began, and its first row is gone.", hidden: 1).last == "The queue is short.")
}

/// Grok goes on by itself once an agent or a command of its is done, under what it said before and how that turn went.
@Test(arguments: [
    "Worked for 0.8s", "Worked for 2m 5s · 1 subagent still running", "Context 96% full. Compacting…",
    "Turn cancelled because a permission was denied in 6.2s.", "Turn failed in 3s: no such model"
]) func whatGroksLastTurnEndedWithIsntSaid(line: String) {
    let said = message("grok", ["Worked for two of them:", "both are on it."])
    let over = said + ["", "     " + line, ""]
    var words = DrawnWords("grok"), woken = DrawnWords("grok")
    words.read(screen("grok", said), columns: 60)
    for rows in [over, over + message("grok", ["The first is back."])] {
        words.read(screen("grok", rows), columns: 60)
        woken.read(screen("grok", rows), columns: 60)
    }
    #expect(words.texts == ["Worked for two of them:\nboth are on it.", "The first is back."])
    #expect(woken.texts == ["The first is back."])
}

/// A line has no letters to meet by. It stays one where the rows that scrolled away meet the others.
@Test func aLineWhereTheRowsMeetStaysOne() {
    var words = DrawnWords("grok")
    let all = ["Two names:", "┌─────┬─────┐", "│ One │ Two │", "└─────┴─────┘", "", "│ Quoted words of so"]
    words.read(screen("grok", message("grok", all)), columns: 60)
    words.read(screen("grok", message("grok", [all[3], "", all[5] + "meone"], first: false)), columns: 60)
    #expect(words.texts == ["Two names:\n\n| One | Two |\n| --- | --- |\n\n> Quoted words of someone"])
}

private let redrawn: [(String, [[String]], String)] = [
    (
        "codex",
        [
            [
                " Case      What it", "           was", "━━━━━━━━  ━━━━━━━━━━", " A drop    lost for",
                " here      good",
                "────────  ──────────", " A quit    empty", " there     after it"
            ],
            [
                " good", "──────────────  ───────", " A quit there    empty", "                 after",
                "                 it",
                "──────────────  ───────", " No space        an", "                 error"
            ]
        ],
        "| Case | What it was |\n| --- | --- |\n| A drop here | lost for good |\n| A quit there | empty after it |\n"
            + "| No space | an error |"
    ),
    // Its last row grew meanwhile, and what is quoted under it begins as that row does.
    (
        "grok",
        [
            [
                "┌────────┬───────┐", "│ Case   │ Now   │", "├────────┼───────┤", "│ A drop │ lost  │",
                "├────────┼───────┤", "│ A quit │ empty │", "│ there  │ after │", "└────────┴───────┘"
            ],
            [
                "│        │      │", "├──────────────┼───────┤", "│ A quit there │ empty │", "│              │ after │",
                "│              │ it    │", "└──────────────┴───────┘", "", "│ A quit there"
            ]
        ], "| Case | Now |\n| --- | --- |\n| A drop | lost |\n| A quit there | empty after it |\n\n> A quit there"
    ),
    // A row that was in the table before stands in this one, too.
    (
        "grok",
        [
            [
                "┌──────┬───────┐", "│ Case │ Now   │", "├──────┼───────┤", "│ Quit │ empty │", "└──────┴───────┘", "",
                "With another agent the same cases end like this:"
            ],
            [
                "With another agent the same cases end like this:", "", "┌──────┬───────┐", "│ Case │ Then  │",
                "├──────┼───────┤", "│ Quit │ empty │", "└──────┴───────┘"
            ]
        ],
        "| Case | Now |\n| --- | --- |\n| Quit | empty |\n\nWith another agent the same cases end like this:\n\n"
            + "| Case | Then |\n| --- | --- |\n| Quit | empty |"
    )
]

/// Muse clears its screen now and then and draws all of it anew, so an older message is the last one there for a moment.
@Test func aMessageFromBeforeIsntTheNextOne() {
    var words = DrawnWords("muse", after: screen("muse", message("muse", ["An old answer."])), columns: 60)
    for row in ["First.", "Then the queue", "First.", "An old", "Then the", "Then the queue."] {
        words.read(screen("muse", message("muse", [row])), columns: 60)
    }
    #expect(words.texts == ["First.", "Then the queue."])
}

/// A table is drawn anew with other widths as it grows, while its first rows have scrolled away.
@Test(arguments: redrawn)
func aTableStaysWholeWhenItIsDrawnAnew(agent: String, looks: [[String]], text: String) {
    var words = DrawnWords(agent)
    for (index, rows) in looks.enumerated() {
        words.read(screen(agent, message(agent, rows, first: index == 0)), columns: 60)
    }
    #expect(words.texts == [text])
}

private let address = "https://example.com/a/long/address.html"
private func link(_ text: String) -> String { "\u{1B}]8;;\(address)\u{1B}\\\(text)\u{1B}]8;;\u{1B}\\" }
private func code(_ text: String) -> String { "\u{1B}[0m\u{1B}[1m\u{1B}[38;2;250;200;100m\(text)\u{1B}[0m" }
private let broken: [(String, [String], String)] = [
    // An agent that marks its links has the whole address on both rows. Grok has none, and breaks after a slash.
    (
        "codex", ["See what was lost in \(link("https://example.com/a/long"))", "\(link("/address.html")) for more"],
        "See what was lost in \(address) for more"
    ),
    (
        "copilot", ["See \(link("https://example.com/a/lo"))", "\(link("ng/address.html")) for more"],
        "See \(address) for more"
    ),
    ("grok", ["See https://example.com/a/", "long/address.html for more"], "See \(address) for more"),
    ("grok", ["See https://example.com/a/", "for more"], "See https://example.com/a/\nfor more"),
    // Each of these takes two columns, so the first row is full: they are words, not code that ends early.
    (
        "codex", ["연결이 끊어지면 대기열이 파일을 잊어버리고 그다음 파일이", "자리를 차지합니다."],
        "연결이 끊어지면 대기열이 파일을 잊어버리고 그다음 파일이\n자리를 차지합니다."
    ),
    // Codex has a blank row after a table only once the text there is whole.
    (
        "codex", [" File    Why", "━━━━━━  ━━━━━━", " Queue   It is", "Nothing else reads it"],
        "| File | Why |\n| --- | --- |\n| Queue | It is |\n\nNothing else reads it"
    ),
    // The window broke a bold phrase into three rows: the one of nothing else isn't a heading.
    (
        "copilot", ["It was \(bold("lost as soon"))", bold("as the connection"), "\(bold("dropped")), always"],
        "It was **lost as soon\nas the connection\ndropped**, always"
    ),
    // Muse leaves a line of code that is longer than the window to the terminal.
    (
        "muse",
        [
            "Look:", "",
            style(museCode, "  let place = min(file.place,") + "\r\n" + style(museCode, " queue.count)"), "", "Over."
        ], "Look:\n\n````\nlet place = min(file.place, queue.count)\n````\n\nOver."
    ),
    // A name in a narrow column, and the row of a table that isn't whole yet.
    (
        "grok",
        [
            "┌────────┬─────┐", "│ File   │ Why │", "├────────┼─────┤", "│ \(code("Queue"))  │ It  │",
            "│ \(code(".swift")) │ is  │", "└────────┴─────┘", "| `Store.sw"
        ], "| File | Why |\n| --- | --- |\n| `Queue.swift` | It is |"
    )
]

/// A star the agent still shows once its paragraph is over is a star. In the last one it may be a mark not closed yet.
@Test func aMarkNotClosedYetStaysAMark() {
    var words = DrawnWords("grok")
    words.read(screen("grok", message("grok", ["Two **stars", "", "Now **the sl"])), columns: 60)
    #expect(words.texts == ["Two \\*\\*stars\n\nNow **the sl"])
}

/// What the window's edge broke is one again, and what the agent draws only once it is whole isn't read before that.
@Test(arguments: broken)
func whatTheWindowBrokeIsWhole(agent: String, rows: [String], text: String) {
    var words = DrawnWords(agent)
    words.read(screen(agent, step(agent) + message(agent, rows)), columns: 60)
    #expect(words.texts == [text])
}

private let green = "38;2;166;227;161"
private let growing: [(String, [([String], String)])] = [
    // The text under code without colours has no blank row before it, and its first word looks like one more row.
    (
        "codex",
        [
            (["$ make test", "ok   1"], "````\n$ make test\n````"),
            (["$ make test", "ok   1", "The"], "````\n$ make test\nok   1\n````"),
            (["$ make test", "ok   1", "The queue"], "````\n$ make test\nok   1\n````\n\nThe queue")
        ]
    ),
    // A folder with what is in it is code at once.
    ("codex", [(["Sources/", "├── Upload/"], "````\nSources/\n````")]),
    // Nor has a paragraph under any other words. Two short ones look like that code, but they grow, or are only two.
    (
        "codex",
        [
            (["Done"], "Done"), (["Done."], "Done."), (["Done.", "Next"], "Done.\n\nNext"),
            (["Done.", "Next I look"], "Done.\n\nNext I look")
        ]
    ),
    ("codex", [(["Done.", "Next I look"], "Done.\n\nNext I look")]),
    // Lines a paragraph breaks itself have none either, so the third one tells.
    (
        "codex",
        [
            (["Fixed"], "Fixed"), (["Fixed in"], "Fixed in"), (["Fixed in", "the queue"], "Fixed in\n\nthe queue"),
            (["Fixed in", "the queue", "and"], "Fixed in\nthe queue\nand")
        ]
    ),
    (
        "codex",
        [
            (
                ["The queue forgets a file whose connection drops, so that", "the order is lost.", "Now it"],
                "The queue forgets a file whose connection drops, so that\nthe order is lost.\n\nNow it"
            )
        ]
    ),
    (
        "codex",
        [
            (
                [
                    style(green, "• ") + "One that goes", "  on until its second row is as full as the window lets it",
                    "Now it"
                ],
                "- One that goes\non until its second row is as full as the window lets it\n\nNow it"
            )
        ]
    ),
    // A quote goes on in its colour, without its mark.
    (
        "codex",
        [
            (
                [style(green, "> Quoted words that go"), style("38;5;6", "on()") + style(green, " so"), "Now it"],
                "> Quoted words that go\n> `on()` so\n\nNow it"
            )
        ]
    ),
    // A heading's mark comes before its words, and a name in code is among them.
    (
        "codex",
        [
            (["Look:", "", code("##")], "Look:\n\n##"),
            (["Look:", "", code("## The ") + style(green, "do()") + code(" call")], "Look:\n\n## The do() call")
        ]
    ),
    ("grok", [([code("The call and ") + bold("why")], "## The call and why")]),
    // Words in italics have a colour, but aren't code.
    ("codex", [([style("3m\u{1B}[" + green, "In italics"), "", "Now it"], "*In italics*\n\nNow it")]),
    // Copilot shows an item's mark before its words, and a line's before it is one.
    (
        "copilot",
        [
            (["Two things:", "-"], "Two things:\n-"), (["Two things:", "--"], "Two things:\n--"),
            (["Two things:", "-5 is one"], "Two things:\n\\-5 is one")
        ]
    ),
    ("copilot", [(["Two things:", "-", "-"], "Two things:\n\\-\n-")]),
    // A name in code looks like a block of it, or like a heading, until its paragraph goes on.
    (
        "codex",
        [
            (["Look:", "", style(green, "retry()")], "Look:"),
            (["Look:", "", style(green, "retry()") + " puts"], "Look:\n\n`retry()` puts")
        ]
    ),
    (
        "grok",
        [
            (["Look:", "", code("retry()")], "Look:"),
            (["Look:", "", code("retry()") + " puts"], "Look:\n\n`retry()` puts")
        ]
    ),
    // Muse's headings are bold, as the first words of a paragraph may be. The largest are underlined, too.
    (
        "muse",
        [
            ([style(museBold, "The queue")], "**The queue**"),
            ([style(museBold, "The queue"), "", "It"], "## The queue\n\nIt"),
            (
                [style(museBold, "The queue"), "", "It", "", style("4m\u{1B}[" + museBold, "Why")],
                "## The queue\n\nIt\n\n# Why"
            )
        ]
    ),
    // So are two of fx's, and each of the others has a look of its own, also with a name in code or a link in it.
    (
        "fx",
        [
            ([bold("The queue")], "**The queue**"),
            ([bold("The queue"), "", "It"], "## The queue\n\nIt"),
            (
                [bold("The queue"), "", "It", "", style("4", "The ") + style("4m\u{1B}[" + fxCode, "do()")],
                "## The queue\n\nIt\n\n### The `do()`"
            )
        ]
    ),
    ("fx", [([style("1m\u{1B}[4", "Why")], "# Why"), ([style("1m\u{1B}[4", "Why"), "", "It"], "# Why\n\nIt")]),
    ("fx", [([style("2m\u{1B}[1", "Fourth"), "", style("2m\u{1B}[4", "Fifth")], "#### Fourth\n\n##### Fifth")]),
    // Its code stands between two lines, and a line alone is one between paragraphs.
    (
        "fx",
        [
            (["Look:", "", faint("─ sh ─────")], "Look:"),
            (["Look:", "", faint("─ sh ─────"), "make", faint("──────────")], "Look:\n\n````sh\nmake\n````"),
            (["Look:", "", faint("─ sh ─────"), "make", "", faint("──────────")], "Look:\n\n````sh\nmake\n````"),
            (
                ["Look:", "", faint("─ sh ─────"), "make", faint("──────────"), "", faint("─────"), "", "Now it"],
                "Look:\n\n````sh\nmake\n````\n\n---\n\nNow it"
            )
        ]
    ),
    // A paragraph that is all in code is one.
    ("fx", [(["Look:", "", style(fxCode, "retry()")], "Look:\n\n`retry()`")])
]

/// What a row is shows only once it goes on. It is left out until then rather than shown as something else.
@Test(arguments: growing)
func aRowIsntTakenForWhatItIsnt(agent: String, looks: [([String], String)]) {
    var words = DrawnWords(agent)
    for (rows, text) in looks {
        words.read(screen(agent, step(agent) + message(agent, rows)), columns: 60)
        #expect(words.texts == [text])
    }
}

/// Copilot's code is told by its colours: those of the light theme, and those of any terminal, which it takes when no
/// window told it which it has. Its field has no frame then.
@Test(arguments: [
    ("38;2;9;105;218", "38;2;36;41;47", ["╻▄▄▄▄▄▄", "┃ ❯"]), ("38;5;6", "38;5;7", ["──────", "❯ ", "──────"])
])
func copilotsCodeIsToldByItsColours(ink: String, sign: String, field: [String]) {
    var words = DrawnWords("copilot")
    let code = [style("38;5;8", "// the slot"), style(ink, "let slot ") + style(sign, "= ") + style(ink, "1")]
    let rows = ["", " ❯ Go on   10:00", ""] + message("copilot", ["Look:", ""] + code) + ["", " ~/uploads"] + field
    words.read(rows.joined(separator: "\r\n"), columns: 60)
    #expect(words.texts == ["Look:\n\n````\n// the slot\nlet slot = 1\n````"])
}

/// A message that waits in Muse until its turn is over.
private let museQueue = [
    style("1m\u{1B}[38;2;121;126;134", "◆ Queued input") + style("38;2;121;126;134", " · ↑ to edit · esc to send now"),
    style(museSign, "└ ") + style("38;2;121;126;134", "Also keep a log")
]
private let notMessages: [(String, [String])] = [
    ("codex", ["\(faint("• "))\(bold("Added")) notes.txt (+2 -0)", "    1 +one"]),
    ("codex", ["\(faint("• "))\(bold("Questions")) 2/2 answered"]),
    ("codex", ["\(faint("• "))Context compacted"]),
    ("codex", ["\(faint("• "))Goal paused \(faint("Objective: Uploads survive Time: 51s."))"]),
    ("codex", ["\(faint("• "))Goal cleared"]),
    ("codex", ["\(faint("• "))No goal to clear \(style("38;5;8", "This thread does not have a goal."))"]),
    ("codex", ["  Explored", "    ▸ Ran make test"]),
    ("codex", ["\(faint("• "))Messages to be submitted after next tool call", "  ↳ Also keep a log"]),
    ("codex", ["  Would you like to run it?", "› 1. Yes, proceed (y)", "  2. No (n)"]),
    ("grok", ["  ◆ Read the queue", "    done"]),
    ("grok", ["    #1 Also keep a log"]),
    ("grok", ["  ❯ Make uploads survive"]),
    ("copilot", [" ● Read the queue", "   │ cat UploadQueue.swift", "   └ 12 lines"]),
    ("copilot", [" ❯ Also keep a log", "   └ [pending]"]),
    ("copilot", [" ● Read the queue", "", " \(faint("[Image: shot.png]"))"]),
    ("muse", [style("1m\u{1B}[" + museGrey, "◆ ") + style(museInk, "Ran touch notes.txt"), "  one row of it"]),
    ("muse", [style(green, "◆ ") + style("1m\u{1B}[" + museInk, "Ran command") + style(museSign, " · 0.1s")]),
    ("muse", [style("1m\u{1B}[" + museGrey, "◆ ") + style(museGrey, "Interrupted")]),
    ("muse", museQueue),
    ("muse", [style("1m\u{1B}[" + green, "◆ ") + style(museInk, "! make test"), "  ok   1"]),
    ("fx", ["\(style(fxCode, "┃")) \(bold("Make uploads survive"))"]),
    ("fx", ["\(style(fxCode, "●")) \(style(fxGrey, "Ran 2 commands ✓"))", style(fxGrey, "├ make test")]),
    ("fx", ["\(bold("✗ "))The picture was not sent. Try again later, or choose", "  another model."]),
    // What it asked, and what it was told.
    ("fx", ["  1) Which order?", "     New", "  2) \(bold("What is it called?"))", "     The queue"])
]

/// The steps, the notes and what waits to be sent aren't the agent's words.
@Test(arguments: notMessages)
func whatIsntAMessageIsLeftOut(agent: String, rows: [String]) {
    var words = DrawnWords(agent)
    words.read(screen(agent, rows), columns: 60)
    #expect(words.texts.isEmpty)
}

/// While Codex asks something, its field is away. What was said to it last isn't the field, and the answer above that
/// isn't a new one.
@Test(arguments: [
    ["  Question 1/1 (1 unanswered)", "  Which limit?", "  › 1. Three", "    2. Five"],
    ["\(faint("• "))One question first.", "", "  Loading"]
])
func anOldAnswerIsntReadAgainWhileCodexAsks(below: [String]) {
    var words = DrawnWords("codex")
    let rows = message("codex", ["The queue is short."]) + ["", "› Ask me one thing", ""] + below
    words.read(rows.joined(separator: "\r\n"), columns: 60)
    #expect(words.texts.isEmpty)
}

private let underMessages: [(String, [String])] = [
    ("codex", ["\(bold("• "))Working (3s • esc to interrupt)"]),
    ("codex", ["\(faint("• "))Queued follow-up inputs", "  ↳ Also keep a log"]),
    ("codex", [faint("  Worked for 14s • 10:00 AM")]),
    ("codex", ["\(faint("  └ "))\(bold("Tip:")) The leader key is \(style(green, "⌃x")). Press it to", "    begin."]),
    ("grok", ["    #1 Also keep a log"]),
    ("copilot", [" ❯ Also keep a log", "   └ [pending]"]), ("copilot", [" " + style("33", "Incomplete response")]),
    ("muse", [style(museInk, "◆") + style(museGrey, " Thinking (3s · esc to interrupt)"), "  The order comes first."]),
    ("muse", museQueue), ("muse", ["  " + style(museCode, "◆ ") + style(museInk, "Plan 2/3 · Keep the order")]),
    ("muse", ["  " + style(museGrey, "Could not change the name."), "  " + style(museGrey, "Try /name again.")]),
    ("muse", [style(museSign, "┌─────┐"), style(museSign, "│ ") + style(museInk, "low │"), style(museSign, "└─────┘")]),
    ("fx", [style(fxGrey, "┋ Also keep a log"), style(fxGrey, "┋ of it")])
]

/// What stands under the message while it is written isn't of it.
@Test(arguments: underMessages)
func whatStandsUnderAMessageIsLeftOut(agent: String, below: [String]) {
    var words = DrawnWords(agent)
    words.read(screen(agent, step(agent) + message(agent, ["The queue is short."]) + [""] + below), columns: 60)
    #expect(words.texts == ["The queue is short."])
}

/// fx's dialogs have its field's place, and how long a turn took stands under its last message.
@Test(arguments: [
    ["────────────", "  Permission needed · Run a command", "  $ make test", "", "  1. Allow once", "", "  esc cancel"],
    [style(fxGrey, "  Ran 1 command · 24s (↑3 ↓20)"), "", style(fxCode, "┃"), "", style(fxGrey, "ask · model")]
])
func whatFxHasUnderItsLastMessageIsLeftOut(below: [String]) {
    var words = DrawnWords("fx")
    let before = [style(fxGrey, "  4s (↑3 ↓10)"), "", "\(style(fxCode, "┃")) \(bold("Look at it"))", ""]
    words.read((before + ["  The queue is short.", ""] + below).joined(separator: "\r\n"), columns: 60)
    #expect(words.texts == ["The queue is short."])
}

/// An answer that broke off is written anew under what came of it, each with its time.
@Test func whatGrokBeginsAnewIsReadOnce() {
    var words = DrawnWords("grok")
    let tries = message("grok", ["The queue is"]) + [""] + message("grok", ["The queue is short.", "", "It ends."])
    words.read(screen("grok", tries), columns: 60)
    #expect(words.texts == ["The queue is short.\n\nIt ends."])
}

/// Codex's plan is one of its messages, under a heading of the program's own.
@Test func codexsPlanIsRead() {
    var words = DrawnWords("codex")
    let plan = [style("48;5;8", "  1. Put the file back"), style("48;5;8", "  2. Free its slot")]
    words.read(screen("codex", ["\(faint("• "))\(bold("Proposed Plan"))", ""] + plan), columns: 60)
    #expect(words.texts == ["1. Put the file back\n2. Free its slot"])
}
