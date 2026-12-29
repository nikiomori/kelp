import Testing

@testable import Agents

// What stands in a list's item, and code that looks like something else.
private let ink = "38;2;205;214;244", teal = "38;2;148;226;213", rose = "38;2;245;194;231"
private let ground = "48;2;28;28;28"
private func dim(_ text: String) -> String { style("2", text) }

private let build = """
    1. Build it:

        ````
        swift build
        ````

        It takes a minute, and nothing else may run meanwhile,
    so it waits.

        - An inner one:

            > Nobody
            > knows

        Then go on.
    2. Look
    """
private let inItems: [(String, [String], String)] = [
    (
        "codex",
        [
            style("38;5;12", "1. ") + "Build it:", "", "   " + style(teal, "swift") + style(ink, " build"), "",
            "   It takes a minute, and nothing else may run meanwhile,", "   so it waits.", "",
            style(teal, "    • ") + "An inner one:", "", style(rose, "      > Nobody"), style(rose, "      knows"), "",
            "   Then go on.",
            style("38;5;12", "2. ") + "Look"
        ], build
    ),
    // Grok sets in neither code nor the rows after a paragraph's first.
    (
        "grok",
        [
            "1. Build it:", "", style(ground, "swift build"), "",
            "   It takes a minute, and nothing else may run meanwhile,", "so it waits.", "", "   • An inner one:", "",
            "     │ Nobody", "     │ knows", "", "   Then go on.", "2. Look"
        ], build
    ),
    // Copilot has no blank rows in a list.
    (
        "copilot",
        [
            "1. Build it:", "   " + style("38;5;6", "swift build"), "   It takes a minute.", "   • An inner one",
            "   • Another:", "     │ Nobody", "   Then go on.", "2. Look"
        ],
        """
        1. Build it:

            ````
            swift build
            ````

            It takes a minute.
            - An inner one
            - Another:

                > Nobody

            Then go on.
        2. Look
        """
    ),
    ("copilot", ["1. Open:", "   │ Nobody", "   Then go on."], "1. Open:\n\n    > Nobody\n\n    Then go on."),
    (
        "copilot", ["1. Open", "   • \(bold("One"))", "   \(bold("Then")) go on"],
        "1. Open\n    - **One**\n\n    **Then** go on"
    ),
    // The second paragraph of an item is still written. Without colours its code looks like words that end early.
    (
        "codex",
        ["• One:", "", "  make it", "  Done.", "", "• Two.", "  And more"],
        "- One:\n\n    ````\n    make it\n    Done.\n    ````\n\n- Two.\n\n    And more"
    ),
    // The words of one that is longer than the window go on in the next row.
    (
        "codex", ["• One item is longer than the window is wide, so it goes on", "  under it"],
        "- One item is longer than the window is wide, so it goes on\nunder it"
    ),
    // A quote has a row without words between its paragraphs.
    ("codex", ["> One.", ">", "> Two."].map { style(rose, $0) }, "> One.\n> \n> Two."),
    // A list right under a paragraph is one, whichever its first number is.
    ("copilot", ["Then:", "3. Look"], "Then:\n\n3. Look"),
    // Muse sets code in by two columns more than the words it stands under.
    (
        "muse",
        [
            style(museSign, "1. ") + style(museInk, "Build it:"), "",
            "  " + style("38;2;255;255;255", "   ") + style(ink, "swift build"), "",
            "   " + style(museInk, "It takes a minute, and nothing else may run meanwhile,"),
            "   " + style(museInk, "so it waits."), "", style(museSign, "   • ") + style(museInk, "An inner one:"), "",
            style(museGrey, "     │ Nobody"), style(museGrey, "     │ knows"), "",
            "   " + style(museInk, "Then go on."),
            style(museSign, "2. ") + style(museInk, "Look")
        ], build
    ),
    // Code after a list, and words of its item's own.
    (
        "muse",
        [
            style(museSign, "• ") + style(museInk, "One"), "", "  " + style(teal, "let") + style(rose, " slot"), "",
            style(museSign, "• ") + style(museInk, "Two"), "",
            "  " + style(museCode, "retry()") + style(museInk, " puts")
        ], "- One\n\n````\nlet slot\n````\n\n- Two\n\n    `retry()` puts"
    ),
    // fx sets numbers in by two columns, and no code.
    (
        "fx",
        [
            "  \(dim("1.")) Build it:", "", dim("────────────"), "swift build", dim("────────────"), "",
            "     It takes a minute, and nothing else may run meanwhile,", "     so it waits.", "",
            "     \(dim("• "))An inner one:", "", "       \(dim("│ "))Nobody", "       \(dim("│ "))knows", "",
            "     Then go on.", "  \(dim("2.")) Look"
        ], build
    ),
    (
        "fx",
        [
            "\(dim("• "))One:", "    \(dim("1.")) First in it", "       \(dim("• "))Second in that",
            "    \(dim("2.")) Third", "\(dim("☐ "))Two", "\(dim("✓ "))Three", "", "  \(dim("1.")) Not in it"
        ],
        """
        - One:
            1. First in it
                - Second in that
            2. Third
        - [ ] Two
        - [x] Three

        1. Not in it
        """
    )
]

/// What an item has under its words stays in it: code, a quote, more words and other items.
@Test(arguments: inItems)
func whatIsInAnItemStaysInIt(agent: String, rows: [String], text: String) {
    var words = DrawnWords(agent)
    words.read(screen(agent, step(agent) + message(agent, rows)), columns: 60)
    #expect(words.texts == [text])
}

private let code: [(String, [String])] = [
    // Codex has no colours for code in a language it doesn't know.
    ("codex", ["Sources/", "├── Upload/", "│   └── Queue.swift", "└── Tests/"]),
    (
        "codex",
        ["> uploads@1.0.0 test", "", " ✓ src/queue.test.ts (3 tests)", " ✗ src/store.test.ts", "", " 3 passed (4)"]
    ),
    ("codex", ["1. Open the list", "2. Take the first file", "• a dot"]),
    // In one it knows, a `>` is alone in its colour, and any other sign has that of what is after it.
    (
        "codex",
        [style(ink, "cat list"), style(teal, ">") + style(ink, " out.txt"), style(teal, "&&") + style(ink, " echo")]
    ),
    ("codex", [style(ink, "1. First"), style(ink, "• a dot")]),
    ("copilot", ["Sources/", "├── Upload/", "└── Tests/", "", "> vitest run"].map { style("38;5;6", $0) }),
    ("grok", ["┌───────┐", "│ Queue │", "└───────┘"].map { style(ground, $0) }),
    ("muse", [style(museCode, "  Sources/"), style(museCode, "  │   └── Queue.swift")]),
    ("muse", ["  " + style(teal, "1. ") + style(ink, "cat list"), "  " + style(teal, "> ") + style(ink, "out.txt")]),
    ("fx", ["1. Open the list", "", "- [ ] a box", "> a quote", "┌───────┐", "│ Queue │", "└───────┘"])
]

/// A row of code may begin as a list's item, a quote or a table does.
@Test(arguments: code)
func whatLooksLikeMarkdownInCodeIsCode(agent: String, rows: [String]) {
    var words = DrawnWords(agent)
    let edge = agent == "fx" ? [dim("─────────")] : []
    let all = ["Look:", ""] + edge + rows + edge + ["", "It is over."]
    words.read(screen(agent, step(agent) + message(agent, all)), columns: 60)
    let code = rows.map { $0.replacing(/\u{1B}\[[\d;]*m/, with: "").dropFirst(agent == "muse" ? 2 : 0) }
        .joined(separator: "\n")
    #expect(words.texts == ["Look:\n\n````\n\(code)\n````\n\nIt is over."])
}
