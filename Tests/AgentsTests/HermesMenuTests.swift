import Agents
import Testing

/// Hermes' boxes over its field, as its terminal drew them.
private enum HermesBoxes {
    static let command = """
        ────────────────────────────────────────
        ❯ Remove it
        ────────────────────────────────────────
        ╭────────────────────────────────────────────────╮
        │ ⚠  Dangerous Command                           │
        │                                                │
        │ rm -rf notes.txt && ls                         │
        │                                                │
        │ ❯ 1. Allow once                                │
        │   2. Allow for this session                    │
        │   3. Add to permanent allowlist                │
        │   4. Deny                                      │
        │                                                │
        │ recursive delete                               │
        ╰────────────────────────────────────────────────╯
          ↑/↓ to select, Enter to confirm  (291s)
        ── ⠸ 💻 rm -rf notes.txt + 1 command · 9s ────────────── Upload queue ─
        ⚠ ❯
        ───────────────────────────────────────────────────────────────────────
         ☤ stand-in · 10/256K · [░░░░░░░░░░] 0% · 1m · ⏱ 9s · …queue (main)
        """
    /// In a window 40 wide, where the field has no line under it.
    static let long = """
        ╭────────────────────────────────────╮
        │ ⚠  Dangerous Command               │
        │                                    │
        │ rm -rf notes.txt && ls && echo the │
        │  queue keeps its order now and     │
        │ … (choose Show full command)       │
        │                                    │
        │ ❯ 1. Allow once                    │
        │   2. Deny                          │
        │   3. Show full command             │
        │                                    │
        │ recursive delete                   │
        ╰────────────────────────────────────╯
          ↑/↓ to select, Enter to confirm  (297s
        ── ⠇ 💻 rm -rf notes.txt + 2 commands...
        ⚠
         ☤ stand-in · 56s · …queue (main)
        """
    static let undo = """
        ╭────────────────────────────────────────────────────────────────────────╮
        │ ⚠  /undo — destroys conversation state                                 │
        │                                                                        │
        │ This removes the last user/assistant exchange from history.            │
        │                                                                        │
        │ ❯ [1] Approve Once — proceed this time only                            │
        │   [2] Always Approve — proceed and silence this prompt permanently     │
        │   [3] Cancel — keep current conversation                               │
        │                                                                        │
        │ Type 1/2/3 or use ↑/↓ then Enter. ESC/Ctrl+C cancels.                  │
        ╰────────────────────────────────────────────────────────────────────────╯
          type 1/2/3, or ↑/↓ to select, Enter to confirm  (114s)
        ──────────────────────────────────────────────────────── Upload queue ─
        ⚠ ❯ type 1/2/3, or use ↑/↓ then Enter
        ───────────────────────────────────────────────────────────────────────
         ☤ stand-in · ~797/256K · [░░░░░░░░░░] ~0% · …queue (main)
        """
    static let question = """
        ╭─ Hermes Agent needs your input ────╮
        │ 3 questions                        │
        │ ✓ Which tests run?                 │
        │     Unit (Recommended)             │
        │ ▸ A slot can be given back at once │
        │   or after the file. Which file    │
        │   goes first?                      │
        │     1. The failed one              │
        │       (Recommended)                │
        │   ❯ 2. The next one in the list,   │
        │       and the failed one after all │
        │       the others                   │
        │     3. Other (type your answer)    │
        │ · Which name?                      │
        ╰────────────────────────────────────╯
          ↑/↓ to select, Enter to lock, Tab next
        ── ⠋ ❓ Which file goes first when th...
        ?
         ☤ stand-in · 42s · …queue (main)
        """
    /// Its own words are open: the field is theirs now.
    static let own =
        question.replacing("│   ❯ 2.", with: "│     2.").replacing(
            "│     3. Other (type your answer)", with: "│   ❯ 3. Other (type below)    "
        )
        .replacing("\n?\n", with: "\n✎ type your answer here and press Enter\n")
    static let open = """
        ╭─ Hermes Agent needs your input ───────────────────────────────╮
        │ 1 question                                                    │
        │ ▸ What is the setting called?                                 │
        │   Type your answer in the prompt below, then press Enter.     │
        ╰───────────────────────────────────────────────────────────────╯
          type your answer and press Enter  (84s)
        ── ⠴ ❓ What is the setting called? · 6s ─────────────── Upload queue ─
        ✎ ❯ type your answer here and press Enter
        ───────────────────────────────────────────────────────────────────────
         ☤ stand-in · 10/256K · [░░░░░░░░░░] 0% · 1m · ⏱ 6s · …queue (main)
        """
    static let several = """
        ╭─ Hermes Agent needs your input ────────────────╮
        │ 2 questions                                    │
        │ ✓ Which file goes first?                       │
        │     The failed one (Recommended)               │
        │ ▸ Which tests run?                             │
        │     [x] 1. Unit (Recommended)                  │
        │   ❯ [x] 2. Screen                              │
        │     [ ] 3. Other (type your answer)            │
        ╰────────────────────────────────────────────────╯
          ↑/↓ to select, Enter to lock, Tab next question  (80s)
        ── ⠇ ❓ Which file goes first? · 10s ─────────────────── Upload queue ─
        ? ❯
        ───────────────────────────────────────────────────────────────────────
         ☤ stand-in · 10/256K · [░░░░░░░░░░] 0% · 59s · ⏱ 10s · …queue (main)
        """
    /// A window too low for the whole of one.
    static let cut = question.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(9)
        .joined(separator: "\n")
}

@Test func whetherHermesMayRunACommandIsRead() throws {
    let menu = try #require(AgentMenu.read(HermesBoxes.command, of: "hermes"))
    #expect(menu.question == "Dangerous Command" && menu.words == ["recursive delete"])
    #expect(menu.command == "rm -rf notes.txt && ls" && !menu.isCut && !menu.isForm)
    #expect(menu.labels == ["Allow once", "Allow for this session", "Add to permanent allowlist", "Deny"])
    #expect(menu.option(for: "allow")?.key == "1" && menu.option(for: "deny")?.key == "4")

    // What shows the rest of a command isn't an answer.
    let long = try #require(AgentMenu.read(HermesBoxes.long, of: "hermes"))
    #expect(long.command == "rm -rf notes.txt && ls && echo the\n queue keeps its order now and" && long.isCut)
    #expect(long.labels == ["Allow once", "Deny"] && long.words == ["recursive delete"])
}

/// A box that a command printed, over what looks like the field, has no title.
@Test func aBoxThatBeginsWithAnswersIsLeftToTheTerminal() throws {
    let screen = """
        ╭────────────╮
        │ ❯ 1. Yes   │
        │   2. No    │
        ╰────────────╯
        ── ⠸ 💻 ls ───────────────────────────────────────────
        ⚠ ❯
        ──────────────────────────────────────────────────────
         ☤ stand-in · 9s · …queue (main)
        """
    let menu = try #require(AgentMenu.read(screen, of: "hermes"))
    #expect(menu.options.isEmpty && menu.command == nil)
}

@Test func aCommandOfHermesItselfIsConfirmed() throws {
    let menu = try #require(AgentMenu.read(HermesBoxes.undo, of: "hermes"))
    #expect(menu.question == "/undo — destroys conversation state" && menu.command == nil)
    #expect(menu.words == ["This removes the last user/assistant exchange from history."])
    #expect(menu.labels == ["Approve Once", "Always Approve", "Cancel"] && menu.options.map(\.key) == ["1", "2", "3"])
    #expect(menu.options.first?.note == "proceed this time only" && menu.isNoCommand && !menu.isForm)
    #expect(menu.option(for: "allow")?.key == "1" && menu.option(for: "deny")?.key == "3")
}

@Test func whatHermesAsksIsRead() throws {
    let menu = try #require(AgentMenu.read(HermesBoxes.question, of: "hermes"))
    #expect(menu.question == "A slot can be given back at once or after the file. Which file goes first?")
    #expect(menu.words.isEmpty && menu.isForm && menu.isNoCommand)
    #expect(
        menu.labels
            == ["The failed one (Recommended)", "The next one in the list, and the failed one after all the others"])
    #expect(menu.options.map(\.key) == ["1", "2"] && menu.options.map(\.marked) == [false, true])
    #expect(menu.ownWords == "3" && !menu.isTyping)

    let own = try #require(AgentMenu.read(HermesBoxes.own, of: "hermes"))
    #expect(own.isTyping && own.labels == menu.labels && own.question == menu.question)

    let open = try #require(AgentMenu.read(HermesBoxes.open, of: "hermes"))
    #expect(open.question == "What is the setting called?" && open.words.isEmpty && open.options.isEmpty)
    #expect(open.isTyping && open.ownWords != nil && open.isForm)
}

/// Several to tick, and a box whose top is out of sight, are the terminal's.
@Test(arguments: [(HermesBoxes.several, "Which tests run?"), (HermesBoxes.cut, nil)])
func whatHermesAsksWithoutAnswersHere(screen: String, question: String?) throws {
    let menu = try #require(AgentMenu.read(screen, of: "hermes"))
    #expect(menu.options.isEmpty && menu.ownWords == nil && menu.question == question)
}

/// Another agent may say what looks like Hermes' field, or fx's dialog, over a question of its own.
@Test func aRuleInAnotherAgentsWordsIsNoDialog() throws {
    let rule = String(repeating: "─", count: 60), said = "\(rule)\n⚠ The queue is full.\n"
    let asked = said + "\n  Which one?\n❯ 1. The first\n  2. The second"
    #expect(AgentMenu.read(said, of: "claude") == nil && AgentMenu.read(said, of: "hermes")?.options.isEmpty == true)
    #expect(AgentMenu.read(asked, of: "claude")?.labels == ["The first", "The second"])
}

/// The sign before its field says what it does, whatever is typed there. In a small window it stands alone.
@Test(
    arguments: [
        ("❯", "idle", nil), ("❯ Fix ⚠ the queue", "idle", nil), (">", "idle", nil), ("⚠️is that a sign", "idle", nil),
        ("☤ ❯", "working", nil), ("☤", "working", nil), ("⠹ ❯ ", "working", nil),
        ("⚠ ❯", "blocked", "permission"), ("⚠", "blocked", "permission"),
        ("? ❯", "blocked", "question"), ("✎ type your answer here", "blocked", "question")
    ] as [(String, String, String?)])
func hermesStateIsReadOffItsField(field: String, state: String, kind: String?) throws {
    let bar = String(repeating: "─", count: 40), status = " ☤ stand-in · 10/256K"
    // Each message stands between two lines, too.
    let above = "\(bar)\n❯ Look at it\n\(bar)\n\n\(bar)\n☤ Hermes\nIt is empty.\n\(bar)\n\n─ 1.2s · 12:27 PM\n"
    let wide = "\(above)\(bar)── Upload queue ─\n\(field)\n\(bar)────────────────\n\(status)"
    for screen in [wide, "\(above)\(bar)\n\(field)\n\(status)"] {
        let shown = try #require(ProgramStatus.shown(on: screen))
        #expect(shown.state == state && shown.kind == kind && shown.app != nil)
    }
    // What it prints goes where the field was, which comes back under it.
    #expect(ProgramStatus.shown(on: above) == nil)
}

/// For a password, or the key of a service, it waits like for a sign-in.
@Test(arguments: ["🔐 ❯", "🔑 ❯"])
func hermesWaitsForASecret(field: String) throws {
    let line = String(repeating: "─", count: 60)
    let shown = try #require(ProgramStatus.shown(on: "\(line)\n\(field)\n\(line)\n ☤ stand-in"))
    #expect(shown.state == "blocked" && shown.kind == nil && shown.msg == ProgramStatus.ask("auth"))
}
