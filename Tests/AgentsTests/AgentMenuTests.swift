import Agents
import Core
import Testing

/// The agents' own dialogs, as their terminals drew them.
private enum Dialogs {
    /// Claude Code's 2.1.358.
    static let claudePlan = """
           Ready to code?

           Here is Claude's plan:
          ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
           1. Put a failed file back in its place
           2. Try it again after 1, 5 and 30 seconds
          ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

          ────────────────────────────────────────────────────────
           Would you like to proceed?

           ❯ 1. Yes, and use auto mode
             2. Yes, manually approve edits
             3. Tell Claude what to change
                shift+tab to approve with this feedback

           ctrl+g to edit in Kelp · ~/.claude/plans/plan-the-queue.md · esc to cancel
        """
    static let claudeTrust = """
        ────────────────────────────────────────────────────────
          Trust this folder?

          /tmp/uploads

          Files here can run code without asking. Learn more

          ❯ No, exit
            Yes, I trust this folder

          enter to confirm · esc to cancel
        """
    static let claudeEdit = """
         Do you want to make this edit to Queue.swift?
         ❯ 1. Yes
           2. Yes, and switch to accept edits (auto-approve file edits and common file commands) for
              this session (shift+tab)
           3. No

         tab to amend · esc to cancel
        """
    static let claudeUnchecked = """
        ────────────────────────────────────────────────────────
         Bash command
         Run the tests

        ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
         Scripts/test.sh
        ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌

         Auto mode can't check actions in this session, so this one needs your approval

         Do you want to proceed?
         ❯ No
           Yes

         tab to amend · esc to cancel
        """
    static let grokCommand = """
             ◆ Running write down the findings
            ◆ Write down the findings… 4.6s                              4.7s ⇣20 [↓][stop]
          ┃
          ┃  ›  Write down the findings
          ┃  │ touch notes.txt && echo "a slot stays taken" >> notes.txt &&·
          ┃  ┆ ls -la reports
          ┃  ←/→ widen/narrow scope
          ┃
          ┃  Auto-review blocked this action: Not confirmed by the user.  Ctrl+F to expand
          ┃
          ┃  2 (●) Yes, proceed
          ┃  3 (○) No, reject (type to add feedback)
          ┃  4 (○) Never allow: touch notes.txt
          ┃    (○) Yes, and don't ask again for anything (always-approve mode)
          ┃
          2/4:select  │  Tab:next option  │  ←/→:scope  │  Ctrl+c:cancel  │  Esc:scrollback
        """
    static let grokLong = """
          ┃  ›  Write down every finding
          ┃  │ mkdir -p reports &&·
          ┃  … Ctrl+F to expand
          ┃
          ┃  2 (○) Yes, allow edits in proj/ and memory for this session
          ┃  3 (●) Yes
          ┃  4 (○) No, reject (type to add feedback)
          ┃
          Tab:permission  │  Ctrl+c:cancel  │  Ctrl+.:shortcuts
        """
    static let grokQuestion = """
          ┃
          ┃  Which file goes first after a failure?
          ┃
          ┃
          ┃  1 (○) The failed one  It keeps its place
          ┃  2 (○) The next one    The failed one goes to the end
          ┃  z (○) Type your answer here
          ┃
          ┃  ↑/↓ navigate · y copy                           Enter:submit
          ┃
          Tab:next answer  │  Esc:scrollback  │  Shift+x:dismiss
        """
    static let grokTrust = """
           main /tmp/uploads

                                                        ⠐⠁⠀⠀⠀⠀⠀⠀

                                         Do you trust the contents of this directory?
                                                  /tmp/uploads

                                   Grok Build may run or modify contents in this directory,
                                                    posing security risks.

                                                Yes, proceed                 y
                                                No, quit                     n

                                                                                                 Grok Build  1.0.116
        """
    static let antigravity = """
        Accessing workspace:

        /tmp/uploads

        Do you trust the contents of this project?

        Antigravity CLI requires permission to read, edit, and execute files here.

        > Yes, I trust this folder
          No, exit

          ↑/↓ Navigate · enter Confirm
        """
    static let copilot = """
        ╭──────────────────────────────────────────────────────────────────╮
        │ Confirm folder trust                                             │
        │ ──────────────────────────────────────────────────────────────── │
        │ ╭──────────────────────────────────────────────────────────────╮ │
        │ │ /tmp/uploads                                                 │ │
        │ ╰──────────────────────────────────────────────────────────────╯ │
        │                                                                  │
        │ Do you trust the files in this folder?                           │
        │                                                                  │
        │ ❯ 1. Yes                                                         │
        │   2. Yes, and remember this folder for                           │
        │      future sessions                                             │
        │   3. No (Esc)                                                    │
        │                                                                  │
        │ ↑/↓ to navigate · enter to select · esc to cancel                │
        ╰──────────────────────────────────────────────────────────────────╯
        """
    static let copilotQuestion = """
        ────────────────────────────────────────────────────────
         Copilot needs information.
         Which limit should the queue use?

         Limit:
         ❯ Three (Recommended)
           Five
           Other (type your answer)

         ↑/↓ select · enter accept · ctrl+d decline · esc cancel
        ────────────────────────────────────────────────────────
        """
    static let copilotTicks = """
        ────────────────────────────────────────────────────────
         Copilot needs information.
         Two things before I start.
          What should happen to the file?  [What goes in the notes?]

         What goes in the notes?:
         ❯ • The cause
           • The fix
           • Other (type your answer)

         ↑/↓ select · space toggle · enter accept · shift+tab prev · ctrl+d decline · esc cancel
        ────────────────────────────────────────────────────────
        """
    static let copilotCommand = """
         ! Write down the findings · awaiting approval
        ╭──────────────────────────────────────────────────────────────────╮
        │ Write down the findings                                          │
        │ ──────────────────────────────────────────────────────────────── │
        │ ╭──────────────────────────────────────────────────────────────╮ │
        │ │ touch notes.txt && ls -la                                    │ │
        │ ╰──────────────────────────────────────────────────────────────╯ │
        │                                                                  │
        │ Do you want to run this command?                                 │
        │                                                                  │
        │ ❯ 1. Yes                                                         │
        │   2. Yes, and don't ask again for `touch` in this repo (/tmp/u)  │
        │   3. No, and tell Copilot what to do differently (Esc to stop)   │
        │                                                                  │
        │ ↑/↓ to navigate · enter to select · esc to cancel                │
        ╰──────────────────────────────────────────────────────────────────╯
        """
    static let copilotPlan = """
        ╭──────────────────────────────────────────────────────────────────╮
        │ Plan Ready for Review                                            │
        │ ──────────────────────────────────────────────────────────────── │
        │ Uploads that survive a lost connection                           │
        │                                                                  │
        │  1. Put a failed file back in its place                          │
        │  2. Try it again after 1, 5 and 30 seconds                       │
        │                                                                  │
        │ ❯ 1. Accept plan and continue in Interactive execution mode      │
        │   (Manual Approval for this session; future defaults unchanged)  │
        │   (recommended)                                                  │
        │   2. Accept plan and continue in Autopilot execution mode        │
        │   3. Exit to Interactive execution mode without running the      │
        │   plan (Manual Approval for this session; future defaults        │
        │   unchanged)                                                     │
        │   4. Suggest changes                                             │
        │                                                                  │
        │ ↑/↓ to navigate · enter to select · esc to cancel                │
        ╰──────────────────────────────────────────────────────────────────╯
        """
    static let cursor = """
          ╭──────────────────────────────────────────────────────────────╮
          │  ⚠ Workspace Trust Required                                  │
          │                                                              │
          │  Do you trust the contents of this directory?                │
          │                                                              │
          │    /tmp/uploads                                              │
          │                                                              │
          │  ▶ [a] Trust this workspace                                  │
          │    [q] Quit                                                  │
          │                                                              │
          │  Use arrow keys to navigate, Enter to select                 │
          ╰──────────────────────────────────────────────────────────────╯
        """
    static let codex = """
          Folder access
          /tmp/uploads

          Trust this folder? Codex can read, edit, and run files here, subject
          to your permission settings. Continue only if you trust these files.

          Your trust decision will be saved.

        › 1. Trust and continue
          2. Back to Agent Command Center

          enter continue · esc back · ⌃c quit
        """
    static let pi = """
        ──────────────────────────────────────────────────────────────────────
         Trust project folder?
         /tmp/uploads

         This allows pi to load .pi settings and resources, install missing
         project packages, and execute project extensions.

         → Trust
           Trust parent folder (/tmp)
           Trust (this session only)
           Do not trust
           Do not trust (this session only)

         ↑↓ navigate  enter select  escape/ctrl+c cancel

        ──────────────────────────────────────────────────────────────────────
        """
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
    /// What is no question, though parts of it look like one.
    static let none = [
        """
        ❯ Look at the queue
          and at its tests

        1. Free the slot
        2. Put the file back
        ────────────────────────────────
        ❯ 1. first idea
        ────────────────────────────────
          Tab:mode
        """,
        """
          │ › Qwen Account with Subscription New                           │
          │   Unlock Qwen Code with Plus/Pro Plan                          │
          │                                                                │
          │   QwenCloud                                                    │
          │   Official recommended setup                                   │
        """,
        """
          ┃  What should the tests cover?
          ┃
          ┃  1 [ ] A lost connection  The network drops
          ┃  2 [ ] A full disk        No space left
        """,
        """
          Which parts?

            1. [x] Queue                     The upload queue
            2. [ ] Tests                     What checks it
          ⟩ 3. Submit answer (1 checked)
            4. Tell Muse what to do instead  Type a direct instruction instead of answering.

          Enter to toggle · Submit row to continue · ↑/↓ to move · Tab for an optional note · Esc to interrupt
        """,
        """
        Changed since the last commit:

          Queue.swift          m
          Retry.swift          a
        """,
        """
        ❯ 1. Free the slot
        This comes first.
          2. Put the file back
          3. Say so to the user when both are done and the tests have passed
        """, ""
    ]
}

@Test(
    arguments: [
        (
            Dialogs.grokCommand,
            [
                "Yes, proceed", "No, reject", "Never allow: touch notes.txt",
                "Yes, and don't ask again for anything (always-approve mode)"
            ], ["2", "3", "4", nil], 0
        ),
        (
            Dialogs.grokLong, ["Yes, allow edits in proj/ and memory for this session", "Yes", "No, reject"],
            ["2", "3", "4"], 1
        ),
        (Dialogs.grokQuestion, ["The failed one", "The next one"], ["1", "2"], nil),
        (Dialogs.grokTrust, ["Yes, proceed", "No, quit"], ["y", "n"], nil),
        (Dialogs.antigravity, ["Yes, I trust this folder", "No, exit"], [nil, nil], 0),
        (Dialogs.copilot, ["Yes", "Yes, and remember this folder for future sessions", "No"], [nil, nil, nil], 0),
        (Dialogs.copilotQuestion, ["Three (Recommended)", "Five"], [nil, nil], 0),
        (
            Dialogs.copilotCommand,
            [
                "Yes", "Yes, and don't ask again for touch in this repo (/tmp/u)",
                "No, and tell Copilot what to do differently"
            ], [nil, nil, nil], 0
        ),
        (
            Dialogs.copilotPlan,
            [
                "Accept plan and continue in Interactive execution mode",
                "Accept plan and continue in Autopilot execution mode",
                "Exit to Interactive execution mode without running the plan"
            ], [nil, nil, nil], 0
        ),
        (Dialogs.cursor, ["Trust this workspace", "Quit"], ["a", "q"], 0),
        (Dialogs.codex, ["Trust and continue", "Don't trust"], [nil, nil], 0),
        (
            Dialogs.pi,
            [
                "Trust", "Trust parent folder (/tmp)", "Trust (this session only)", "Do not trust",
                "Do not trust (this session only)"
            ], [nil, nil, nil, nil, nil], 0
        ),
        (Dialogs.museTrust, ["Trust and continue", "Quit"], [nil, nil], 0),
        (
            Dialogs.museCommand,
            ["Allow this stage once", "Always allow in this workspace: rm ...", "Abort the entire command"],
            ["y", "p", "\u{1B}"], 0
        ),
        (Dialogs.museQuestion, ["The failed one", "The next one", "None of the above"], [nil, nil, nil], 0),
        (Dialogs.museSends, ["Submit answers", "Interrupt turn"], [nil, nil], 0)
    ] as [(String, [String], [String?], Int?)])
func anOpenQuestionIsReadWithItsAnswers(_ screen: String, labels: [String], keys: [String?], marked: Int?) throws {
    let menu = try #require(AgentMenu.read(screen))
    #expect(menu.labels == labels)
    #expect(menu.options.map(\.key) == keys)
    #expect(menu.options.firstIndex(where: \.marked) == marked)
}

/// A digit known by heart from the terminal means the same on Kelp's card: Grok's menu leaves out the one of an answer it
/// doesn't offer, and has none beside its last. A menu with letters has Kelp's digits, since a message may begin with one.
@Test(
    arguments: [
        (Dialogs.grokCommand, ["2", "3", "4", nil]), (Dialogs.grokLong, ["2", "3", "4"]),
        (Dialogs.grokQuestion, ["1", "2"]), (Dialogs.grokTrust, ["1", "2"]), (Dialogs.copilot, ["1", "2", "3"])
    ] as [(String, [String?])])
func eachAnswerKeepsItsDigit(_ screen: String, keys: [String?]) throws {
    let menu = try #require(AgentMenu.read(screen))
    var session = Session(cwd: "/", command: "grok")
    session.choiceKeys = menu.digits
    #expect(session.keys(of: menu.labels) == keys)
}

@Test(arguments: Dialogs.none) func whatOnlyLooksLikeAMenuIsNone(_ screen: String) {
    #expect(AgentMenu.read(screen) == nil)
}

/// A message that begins with a number, as Codex, Claude Code and Grok have it in their history, is none while their input
/// box stands under it. A menu in the box's place is one, and without either nothing tells.
@Test(arguments: [
    ("› 1. the queue\n  2. its tests\n\n• I have it.", "› Ask Codex to do anything\n\n  gpt-5.4 · /tmp/uploads"),
    ("❯ 1. the queue\n  2. its tests\n\n⏺ I have it.", "──────────\n❯ \n──────────\n  ⏵⏵ accept edits on"),
    ("  ❯ 1. the queue\n    2. its tests\n\n  I have it.", "  ╭────────╮\n  │ ❯      │\n  ╰────────╯\n  Shift+Tab:mode")
])
func aNumberedMessageOverTheInputBoxIsNoMenu(_ message: String, box: String) {
    let shown = "\(message)\n\n\(box)", menu = "\(message)\n\n  Run it?\n\n❯ 1. Yes, proceed\n  2. No, stop here"
    #expect(StartupQuestion.inputBoxIsLast(on: shown) && AgentMenu.read(shown) == nil)
    #expect(!StartupQuestion.inputBoxIsLast(on: menu) && AgentMenu.read(menu)?.question == "Run it?")
    #expect(!StartupQuestion.inputBoxIsLast(on: message) && !StartupQuestion.inputBoxIsLast(on: "I have it."))
}

@Test func whatStandsAboveTheAnswersIsReadToo() throws {
    let command = try #require(AgentMenu.read(Dialogs.grokCommand))
    #expect(command.command == #"touch notes.txt && echo "a slot stays taken" >> notes.txt && ls -la reports"#)
    #expect(command.words == ["Write down the findings", "Auto-review blocked this action: Not confirmed by the user."])
    #expect(!command.isCut && !command.isAway)
    // Without a blank row under the command, what is said of it is still a line of its own.
    let tight = Dialogs.grokCommand.replacing(/\n[ ┃]*(?=\n[ ┃]*Auto-review)/, with: "")
    #expect(tight != Dialogs.grokCommand && AgentMenu.read(tight)?.words == command.words)
    let long = try #require(AgentMenu.read(Dialogs.grokLong))
    #expect(long.isCut && long.isAway)
    let short = Dialogs.antigravity.replacing("the contents of this project?", with: "`npm run build -- --pro…`?")
    #expect(AgentMenu.read(short)?.isCut == true && AgentMenu.read(Dialogs.antigravity)?.isCut == false)
    let question = try #require(AgentMenu.read(Dialogs.grokQuestion))
    #expect(question.question == "Which file goes first after a failure?" && question.words.isEmpty)
    #expect(question.options.map(\.note) == ["It keeps its place", "The failed one goes to the end"])
    let copilots = try #require(AgentMenu.read(Dialogs.copilotQuestion))
    #expect(copilots.question == "Which limit should the queue use?" && copilots.words == ["Limit:"])
    let field = Dialogs.copilotQuestion.replacing("Limit:", with: "Which one?:")
    #expect(AgentMenu.read(field)?.question == "Which one?")
    #expect(copilots.ownWords == "\u{1B}[B" && !copilots.isTyping)
    let other = Dialogs.copilotQuestion.replacing("❯ Three", with: "  Three")
        .replacing("  Other (type your answer)", with: "❯ Other (type your answer below)")
    let line = String(repeating: "─", count: 56)
    let typing = try #require(AgentMenu.read("\(other)\n\(line)\n❯ Type your answer...\n\(line)"))
    #expect(typing.isTyping && typing.isSame(as: copilots) && !typing.options.contains(where: \.marked))
    let ticks = try #require(AgentMenu.read(Dialogs.copilotTicks))   // it is asked, but answered in the terminal
    #expect(ticks.question == "What goes in the notes?" && ticks.options.isEmpty && ticks.ownWords == nil)
    let trust = try #require(AgentMenu.read(Dialogs.grokTrust))
    #expect(
        trust.words == [
            "/tmp/uploads", "Grok Build may run or modify contents in this directory, posing security risks."
        ])
    let codex = try #require(AgentMenu.read(Dialogs.codex))
    #expect(codex.words.first == "Folder access /tmp/uploads")
    #expect(codex.words.dropFirst().first?.hasPrefix("Codex can read, edit, and run files here") == true)
    let folder = try #require(AgentMenu.read(Dialogs.pi))
    #expect(folder.words.first == "/tmp/uploads")
}

/// Whichever agent asks whether to trust the folder, its card is headed alike.
@Test(arguments: [
    Dialogs.claudeTrust, Dialogs.grokTrust, Dialogs.antigravity, Dialogs.copilot, Dialogs.cursor, Dialogs.codex,
    Dialogs.pi, Dialogs.museTrust
])
func theTrustQuestionHasOneName(_ screen: String) {
    #expect(AgentMenu.read(screen)?.question == "Trust this folder?")
}

/// What an agent reports of it has that name too, and trusting something else keeps its own words.
@Test func onlyTheTrustQuestionHasThatName() {
    #expect(StartupQuestion.named("trust this folder") == StartupQuestion.trust)
    for other in ["Do you trust the hooks of this project?", "Trust this folder and its hooks?", "Trust this server?"] {
        #expect(StartupQuestion.named(other) == other)
    }
}

/// Of Claude Code's own: the card says neither the key an answer has in the terminal nor the name of a link, whose
/// address isn't on the screen.
@Test func whatOnlyTheTerminalHasIsLeftOut() throws {
    let trust = try #require(AgentMenu.read(Dialogs.claudeTrust))
    #expect(trust.labels == ["No, exit", "Yes, I trust this folder"])
    #expect(trust.words == ["/tmp/uploads", "Files here can run code without asking."])
    let edit = try #require(AgentMenu.read(Dialogs.claudeEdit, columns: 97))
    #expect(
        edit.labels == [
            "Yes",
            "Yes, and switch to accept edits (auto-approve file edits and common file commands) for this session", "No"
        ])
}

/// Behind a gateway that has no check for its auto mode Claude Code asks in a dialog of its own, with no numbers.
@Test func aCommandAutoModeCantCheckIsAsked() throws {
    let menu = try #require(AgentMenu.read(Dialogs.claudeUnchecked, columns: 100))
    #expect(menu.question == "Do you want to proceed?" && menu.labels == ["No", "Yes"])
    #expect(menu.words == ["Auto mode can't check actions in this session, so this one needs your approval"])
    #expect(menu.options.map(\.marked) == [true, false] && menu.options.allSatisfy { $0.key == nil })
}

/// A long answer goes on right under its number, but a line as far in over the first answer is the question.
@Test func aMenuBeginsWithItsFirstAnswer() {
    let menu = AgentMenu.read("  Which one?\n› 1. The first, which is\n  long\n  2. The second")
    #expect(menu?.question == "Which one?" && menu?.labels == ["The first, which is long", "The second"])
}

/// What to change in Copilot's plan goes into the last row of its menu, where the words take the place of its own.
@Test func copilotsPlanTakesWordsInItsLastRow() throws {
    let plan = try #require(AgentMenu.read(Dialogs.copilotPlan))
    #expect(plan.question == PlanAsk.question && plan.words.isEmpty && plan.ownWords == "\u{1B}[B" && !plan.isTyping)
    #expect(
        plan.options.map(\.note) == [
            "(Manual Approval for this session; future defaults unchanged) (recommended)", "",
            "(Manual Approval for this session; future defaults unchanged)"
        ])
    let there = Dialogs.copilotPlan.replacing("❯ 1. Accept", with: "  1. Accept")
        .replacing("  4. Suggest changes", with: "❯ 4. The third first ")
    let typing = try #require(AgentMenu.read(there))
    #expect(typing.isTyping && typing.isSame(as: plan) && !typing.options.contains(where: \.marked))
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

/// So does what to change in Claude Code's, which stays the same question while words are written there.
@Test func claudesPlanTakesWordsInItsLastRow() throws {
    let plan = try #require(AgentMenu.read(Dialogs.claudePlan))
    #expect(plan.labels == ["Yes, and use auto mode", "Yes, manually approve edits"])
    #expect(plan.ownWords == "3" && !plan.isTyping)
    for words in ["Tell Claude what to change", "2 tries are enough", "The third one first,\n        then its tests"] {
        let there = Dialogs.claudePlan.replacing("❯ 1. Yes", with: "  1. Yes")
            .replacing("  3. Tell Claude what to change", with: "❯ 3. \(words)")
        let typing = try #require(AgentMenu.read(there))
        #expect(typing.isTyping && typing.isSame(as: plan) && !typing.options.contains(where: \.marked), "\(words)")
    }
}

/// "Allow" is the yes to this one time, never the one that stops the agent from asking.
@Test(
    arguments: [
        (Dialogs.grokCommand, "Yes, proceed", "No, reject"), (Dialogs.grokLong, "Yes", "No, reject"),
        (Dialogs.grokTrust, "Yes, proceed", "No, quit"),
        (Dialogs.antigravity, "Yes, I trust this folder", "No, exit"), (Dialogs.copilot, "Yes", "No"),
        (Dialogs.copilotCommand, "Yes", "No, and tell Copilot what to do differently"),
        (
            Dialogs.copilotPlan, "Accept plan and continue in Interactive execution mode",
            "Exit to Interactive execution mode without running the plan"
        ),
        (Dialogs.cursor, "Trust this workspace", "Quit"), (Dialogs.pi, "Trust", "Do not trust"),
        (Dialogs.codex, "Trust and continue", "Don't trust"),
        (Dialogs.claudeTrust, "Yes, I trust this folder", "No, exit"),
        (Dialogs.claudeUnchecked, "Yes", "No"),
        (Dialogs.grokQuestion, nil, nil), (Dialogs.museTrust, "Trust and continue", "Quit"),
        (Dialogs.museCommand, "Allow this stage once", "Abort the entire command"), (Dialogs.museQuestion, nil, nil)
    ] as [(String, String?, String?)])
func allowIsTheYesToThisTime(_ screen: String, allow: String?, deny: String?) throws {
    let menu = try #require(AgentMenu.read(screen))
    #expect(menu.option(for: "allow")?.label == allow && menu.option(for: "deny")?.label == deny)
}

/// A dialog of Claude Code's own that takes keys, not answers, is asked by its title. Under the line of its prompt only
/// hints stand.
@Test(arguments: [
    ("  Auto mode can't check actions in this session\n\n  You can stay.\n\n  enter to stay · esc to cancel", false),
    (
        "  Auto mode can't check actions in\n  this session\n\n  You can\n  stay.\n\n  enter to stay\n  · esc to go\n",
        false
    ),
    (
        "  Auto mode can't check actions in this session\n\n  You can stay.\n\n  enter to stay · esc to\n  cancel",
        false
    ),
    ("  ⏵⏵ auto mode on (shift+tab to cycle) · esc to interrupt", true), ("  ? for shortcuts\n\n  One moment", true),
    ("", true)
])
func aClaudeCodeDialogIsAskedByItsTitle(under line: String, isPrompt: Bool) {
    let menu = AgentMenu.claudes("⏺ I run them now.\n\(String(repeating: "─", count: 60))\n" + line)
    #expect(menu?.question == (isPrompt ? nil : "Auto mode can't check actions in this session"))
    #expect(menu?.options.isEmpty != false && AgentMenu.read(line) == nil)
}
