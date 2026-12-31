import Testing

@testable import Agents

/// The colours of Hermes' name and of the lines around each message, of its words, and of what it says beside.
private let gold = "38;5;214", cream = "38;5;230", grey = "38;2;139;134;130"
private let bar = style(gold, String(repeating: "─", count: 40))

private func said(_ rows: [String]) -> [String] {
    [bar, style("1m\u{1B}[" + gold, "☤ Hermes")] + rows.map { $0.isEmpty ? "" : style(cream, $0) }
}
/// `rows` over its field, and `dock` between them.
private func screen(_ rows: [String], dock: [String] = []) -> String {
    let line = style(grey, String(repeating: "─", count: 60))
    let field = [line, "☤ ❯ type to redirect this turn", line, " ☤ stand-in · 1s"]
    return (rows + [""] + dock + field).joined(separator: "\r\n")
}
/// What stands over a message: the user's own, and a step.
private let before = [
    bar, style("1m\u{1B}[" + gold, "❯") + " " + bold("Look at it"), bar, "",
    "💻 \(bold("$")) cat Sources/Queue.swift  \(style("2", "0.2s"))", ""
]

private let written: [([String], String)] = [
    (
        [
            "Two things:", "", "- One", "  - in it", "* Two", "", "1. First", "2. Second", "", "- [x] Done",
            "- [ ] Open", "", "> Nobody knows.", "", "| File | Why  |", "|------|------|", "| a.md | lost |", "",
            "It is over."
        ],
        """
        Two things:

        - One
            - in it
        - Two

        1. First
        2. Second

        - [x] Done
        - [ ] Open

        > Nobody knows.

        | File | Why  |
        |------|------|
        | a.md | lost |

        It is over.
        """
    ),
    // The lines around code are blank rows, and the first may name its language.
    (
        [
            "Look:", "", "swift", "func retry() {", "    // - the slot", "", "}", "", "", "Then:", "", "",
            "$ make test", "ok   1", "", "", "It is over."
        ],
        """
        Look:

        ````swift
        func retry() {
            // - the slot

        }
        ````

        Then:

        ````
        $ make test
        ok   1
        ````

        It is over.
        """
    ),
    (
        ["Look:", "", "", "one", "", "", "", "two", "", "", "- Three"],
        "Look:\n\n````\none\n````\n\n````\ntwo\n````\n\n- Three"
    ),
    (
        ["Look:", "", "python", "def one():", "    pass", "", "", "def two():", "    pass", "", "", "It is over."],
        "Look:\n\n````python\ndef one():\n    pass\n\n\ndef two():\n    pass\n````\n\nIt is over."
    ),
    // A word like that may be one of a paragraph, or all of it.
    (["Look:", "", "swift"], "Look:"), (["Look:", "", "swift", "", "It is"], "Look:\n\nswift\n\nIt is")
]

/// Hermes prints its lines as they are, but for most marks inside them.
@Test(arguments: written)
func whatHermesPrintsIsReadAsMarkdown(rows: [String], text: String) {
    var words = DrawnWords("hermes")
    words.read(screen(before + said(rows)), columns: 60)
    #expect(words.texts == [text])
}

/// Each line comes once it is finished, the first ones scroll away with the name over them, and the next message comes
/// after.
@Test func hermesMessageIsFollowedAsItGrows() {
    var words = DrawnWords("hermes", after: screen(before + said(["An old answer."]) + [bar]), columns: 60)
    func see(_ rows: [String]) -> [String] {
        words.read(screen(rows), columns: 60)
        return words.texts
    }
    #expect(see(before + said(["An old answer."]) + [bar]).isEmpty && see(before + said([])).isEmpty)
    #expect(see(before + said(["The queue forgets a file."])) == ["The queue forgets a file."])
    let all = ["The queue forgets a file.", "", "- Its slot is freed", "- and its place is lost", "", "It is over."]
    let text = "The queue forgets a file.\n\n- Its slot is freed\n- and its place is lost\n\nIt is over."
    #expect(see(said(Array(all.prefix(4)))) == [text.replacing("\n\nIt is over.", with: "")])
    #expect(see(all.dropFirst(2).map { $0.isEmpty ? "" : style(cream, $0) }) == [text])
    #expect(see(all.dropFirst(3).map { $0.isEmpty ? "" : style(cream, $0) } + [bar, "", "─ 2.7s · 2:23 PM"]) == [text])
    #expect(see([bar, "", "─ 2.7s · 2:23 PM", ""] + before + said(["Another one."])) == [text, "Another one."])
}

/// What it has at work beside its turn is said over the field, also before it said a word itself.
@Test func whatHermesHasAtWorkIsNoMessage() {
    let ground = "m\u{1B}[48;5;234"
    let dock = [
        style("1m\u{1B}[38;5;94" + ground, " Subagents · 2 live · Ctrl+T expand · Ctrl+R collapse"),
        style("38;5;250" + ground, " ● Count the sources · 3s · running")
    ]
    var words = DrawnWords("hermes")
    words.read(screen(before + said([]), dock: dock), columns: 60)
    #expect(words.texts.isEmpty)
    words.read(screen(before + said(["They are at work."]), dock: dock), columns: 60)
    #expect(words.texts == ["They are at work."])
}

/// At a stop it says that under its name, and only then the words that it had ready.
@Test func whatHermesHadReadyAtAStopIsRead() {
    var words = DrawnWords("hermes")
    let stopped = before + said([]) + ["⚡ Interrupting agent... (press Ctrl+C again to force exit)"]
    words.read(screen(stopped), columns: 60)
    #expect(words.texts.isEmpty)
    words.read(screen(stopped + [style(cream, "⚡ It forgets a"), bar, "⚡ Interrupted."]), columns: 60)
    #expect(words.texts == ["⚡ It forgets a"])
}

/// In its older look a frame is around the name, and in a frame of its own stands a step, which no message is.
@Test func hermesOlderLookIsRead() {
    let edge = "1m\u{1B}[38;5;220"
    var words = DrawnWords("hermes")
    let rows = [
        bar, "", "  ┊ 💻 $         make test  1.4s", "",
        style(edge, "╭─ ☤ Hermes ─────────────────────────╮"), style(cream, "It is over."),
        style(edge, "╰────────────────────────────────────╯")
    ]
    words.read(screen(rows), columns: 60)
    #expect(words.texts == ["It is over."])
}

/// The user's words, the steps and the notes aren't its message.
@Test(arguments: [
    before, [bar, style("1m\u{1B}[" + gold, "❯") + " " + bold("☤ Hermes"), bar, "", style(cream, "Not said.")],
    ["⚡ Interrupted during API call.", "", "─ 9.6s · 12:48 PM"], ["Welcome to Hermes Agent!"],
    said(["Operation interrupted: waiting for model response (5.5s elapsed)."])
])
func whatHermesDoesntSayIsLeftOut(rows: [String]) {
    var words = DrawnWords("hermes")
    words.read(screen(rows), columns: 60)
    #expect(words.texts.isEmpty)
}
