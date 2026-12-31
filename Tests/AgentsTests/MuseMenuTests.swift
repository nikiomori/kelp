import Agents
import Testing

/// Muse's boxes, as its terminal drew them.
extension Dialogs {
    static let museTrust = """
        Do you trust this workspace?
        Workspace: /tmp/uploads

        Trusting allows project-local skills, rules, hooks, MCP servers, and plugin config to load and run before the
        model runs.
        Only trust this workspace when you trust its contents.

        ⟩ 1  Trust and continue
          2  Quit

        Use Up/Down or 1/2, then Enter. Esc quits.
        """
    static let museCommand = """
        ❯ Write down the findings

        ◆ Calling tools (4s · esc to interrupt)

        ── Voice input (⌥ + v to start) ──────────────────────────────────────────────────────────────────
        Would you like to run the following command?

          $ rm -f notes.txt the-notes-of-the-day-before.txt && echo "a slot stays taken" >
            notes.txt
          Stage 1/2
          Current argv: ["rm","-f","notes.txt","the-notes-of-the-day-
                        before.txt"]

        ⟩ 1. Allow this stage once (y)
          2. Always allow in this workspace: rm ... (p)
          3. Abort the entire command (esc)
        Change approval defaults in /permissions
        ──────────────────────────────────────────────────────────────────────────────────────────────────
          stand-in · low · /tmp/uploads
        """
    static let museLines = """
        ── Voice input (⌥ + v to start) ──────────────────────────────────────────────────────────────────
        Would you like to run the following command?

          $ for i in 1 2 3; do
          │   rm -f old$i.txt
          │
          │   echo "$i is gone, and nobody will miss it in the days
            to come"
          │ done

        ⟩ 1. Yes, proceed (y)
          2. No, and tell Muse Code what to do differently (esc)
        Change approval defaults in /permissions
        ──────────────────────────────────────────────────────────────────────────────────────────────────
        """
    static let museQuestion = """
        ❯ Look at the queue

        ◆ Request user input Order, Name — running (4s)

          Which file goes first after a failure, now that two of them may fail at
          once?

          ⟩ 1. The failed one                It keeps its place, and the files after it wait
                                             until it is through
            2. The next one                  The failed one goes to the end
            3. None of the above             Optionally, add details in notes (tab).
            4. Tell Muse what to do instead  Type a direct instruction instead of answering.

          1 of 2
          Enter to select · ↑/↓ to move · ←/→ to switch question · Tab for an optional note · Esc to interrupt

        ── Voice input (⌥ + v to start) ──────────────────────────────────────────────────────────────────
        ❯
        ──────────────────────────────────────────────────────────────────────────────────────────────────
        """
    static let museSends = """
        ◆ Request user input Order, Name — running (9s)

          Review answers before submit · Enter to edit or submit · ↑/↓ to move · Esc to go back
            Order: The failed one
            Name: Queue
          ⟩ Submit answers
            Interrupt turn

        ── Voice input (⌥ + v to start) ──────────────────────────────────────────────────────────────────
        ❯
        """
}

/// Muse asks about a command a part at a time, and has a row for words of one's own under the answers to its questions.
@Test func musesDialogsAreReadWhole() throws {
    let command = try #require(AgentMenu.read(Dialogs.museCommand))
    #expect(command.question == "Would you like to run the following command?" && !command.isCut)
    #expect(
        command.command
            == "rm -f notes.txt the-notes-of-the-day-before.txt && echo \"a slot stays taken\" > notes.txt")
    #expect(
        command.words == [
            #"Stage 1/2 Current argv: ["rm","-f","notes.txt","the-notes-of-the-day-before.txt"]"#
        ])
    // At first it doesn't say what it asks, nor take keys.
    let first = Dialogs.museCommand.replacing(
        "Would you like to run the following command?", with: "Approval request · keys active in a moment")
    #expect(AgentMenu.read(first) == command && AgentMenu.read(first.replacing("$ rm", with: "rm")) == nil)
    let lines = try #require(AgentMenu.read(Dialogs.museLines))
    #expect(
        lines.command == """
            for i in 1 2 3; do
              rm -f old$i.txt

              echo "$i is gone, and nobody will miss it in the days to come"
            done
            """)
    #expect(!lines.isCut && lines.words.isEmpty && lines.option(for: "allow")?.label == "Yes, proceed")
    // Of a long one it shows the first lines and the last.
    let short = Dialogs.museLines.replacing(
        "  │\n", with: "  … 77 command rows omitted      ctrl+o view full command\n")
    let cut = try #require(AgentMenu.read(short))
    #expect(cut.isCut && cut.command == "for i in 1 2 3; do\n  rm -f old$i.txt")
    let asked = try #require(AgentMenu.read(Dialogs.museQuestion))
    #expect(
        asked.question == "Which file goes first after a failure, now that two of them may fail at once?"
            && asked.words.isEmpty)
    #expect(
        asked.options.map(\.note) == [
            "It keeps its place, and the files after it wait until it is through", "The failed one goes to the end", ""
        ])
    #expect(asked.ownWords == "3" && !asked.isTyping && asked.isForm && asked.ownLimit == 500)
    // Beside a command its step has another name, cut in a narrow window, and the seconds in it go on.
    for step in [
        "Request user input ×1 · Running 1 command…", "Running 1 command · Request user input ×1… (6s)",
        "Running 1 command · Request us… (22s)"
    ] {
        let beside = Dialogs.museQuestion.replacing("Request user input Order, Name — running (4s)", with: step)
        #expect(AgentMenu.read(beside) == asked)
    }
    let there = Dialogs.museQuestion.replacing("⟩ 1.", with: "  1.").replacing("  3. None", with: "⟩ 3. None")
    let onRow = try #require(AgentMenu.read(there))
    #expect(onRow.ownWords == "\t" && !onRow.isTyping && onRow.isSame(as: asked))
    let note = "      Note (optional): The queue keeps its order, and a failed file goes back to\n      where it was▌\n"
    let field = there.replacing("    4. Tell", with: note + "    4. Tell")
    let typing = try #require(AgentMenu.read(field))
    #expect(typing.isTyping && typing.isSame(as: asked))
    // One opened beside another answer would take the number for a word.
    let aside = Dialogs.museQuestion.replacing("    2. The", with: note + "    2. The")
    let other = try #require(AgentMenu.read(aside))
    #expect(other.ownWords == nil && !other.isTyping && other.isSame(as: asked))
    let sends = try #require(AgentMenu.read(Dialogs.museSends))
    #expect(sends.question == "Review answers before submit" && sends.words == ["Order: The failed one", "Name: Queue"])
    #expect(sends.isForm && !cut.isForm)
}
