import Core
import Foundation
import Testing

@testable import Agents

// A question an agent's hook tells and its screen has the answers to. The screens are as Codex 0.180 and Qwen Code 0.32
// draw them.

private func ask(_ tool: String, _ input: JSONValue) -> ToldAsk? {
    let hook = JSONValue.obj([
        "hook_event_name": "PermissionRequest", "tool_name": .string(tool), "tool_input": input,
        "cwd": "/tmp/uploads"
    ])
    return SessionHook.notification(of: hook).flatMap { ToldAsk($0) }
}
private func run(_ command: String, _ why: String? = nil) -> ToldAsk? {
    ask("Bash", .obj(["command": .string(command), "description": why.map(JSONValue.string) ?? .null]))
}
private func form(_ questions: [(String, [(String, String)])], several: Bool = false) -> ToldAsk? {
    let pages = questions.map { question, options in
        JSONValue.obj([
            "question": .string(question), "multiSelect": .bool(several),
            "options": .array(options.map { .obj(["label": .string($0.0), "description": .string($0.1)]) })
        ])
    }
    return ask("AskUserQuestion", .obj(["questions": .array(pages)]))
}

private enum Shown {
    /// Two commands asked about at once: the transcript names the other one too.
    static let codex = """
        › Look at the queue

        • Two things to do.
            ▸ 2 tool calls · Running touch notes-2.txt

          Would you like to run the following command?

          Environment: local

          Reason: May I add a notes file?

          $ touch notes.txt

        › 1. Yes, proceed (y)
          2. Yes, and don't ask again for commands that start with `touch notes.txt` (p)
          3. No, and tell Codex what to do differently (esc)

          Press enter to confirm or esc to cancel
        """
    static let codexNext = """
        › Look at the queue

        • Two things to do.
            ▸ Running touch notes.txt

        ✔ You approved codex to run touch notes.txt this time

            ▸ Running touch notes-2.txt

          Would you like to run the following command?

          Environment: local

          Reason: May I add a second one?

          $ touch notes-2.txt

        › 1. Yes, proceed (y)
          2. Yes, and don't ask again for commands that start with `touch notes-2.txt` (p)
          3. No, and tell Codex what to do differently (esc)

          Press enter to confirm or esc to cancel
        """
    /// In a narrow window, a command of several lines with no "don't ask again".
    static let codexLong = """
          Would you like to run the following command?

          Environment: local

          Reason: May I write the notes into the project?

          $ cat > notes.md <<'EOF'
          # Upload queue

          - the slot was freed twice
          EOF
          ls -la notes.md && wc -l
          notes.md

        › 1. Yes, proceed (y)
          2. No, and tell Codex what to do differently (esc)

          Press enter to confirm or esc to cancel
        """
    static let codexEdit = """
        • Added notes.txt (+2 -0)
            1 +The queue frees a slot twice.
            + Show details

          Would you like to make the following edits?

          Description: Apply proposed file edits
          Destination: /tmp/uploads/notes.txt

        › 1. Yes, proceed (y)
          2. Yes, and don't ask again for these files (a)
          3. No, and tell Codex what to do differently (esc)

          Press enter to confirm or esc to cancel
        """
    static let codexForm = """
        › Look at the queue

        • One question first.

          Question 1/2 (2 unanswered)
          How many uploads should the queue run at the same time once
          a dropped connection no longer frees a slot twice?

          › 1. Three (Recommended)  What the server allows for one
                                    account, so nothing is refused
            2. Five                 Faster on a good line, but the
                                    server refuses the fourth
            3. None of the above    Optionally, add details in notes
                                    (tab)

          tab to add notes | enter to submit answer | esc to interrupt
        """
    static let codexNotes = """
          Question 2/2 (1 unanswered)
          What goes in the notes?

            1. The cause          Why slots stayed taken
            2. The fix            What changed
          › 3. None of the above  Optionally, add details in notes (tab)
          ────────────────────────────────────────────────────────────────
          › Add notes
          ────────────────────────────────────────────────────────────────
          tab or esc to clear notes | enter to submit all
        """
    /// Not about anything told.
    static let codexModels = """
          Select Model and Effort

        › 1. gpt-6-luna   Fast
          2. gpt-6-terra  Thorough

          Press enter to confirm or esc to go back
        """

    static func qwen(_ dialog: String) -> String {
        """
          Tips: Add a QWEN.md file to give Qwen Code persistent project context.

          > Look at the queue

        \(dialog)

          ⠏ Waiting for user confirmation...
        """
    }
    static let qwenCommand = qwen(
        """
          ◆︎ I will make a second file.
          ? Shell touch /tmp/uploads/notes-2.txt && ls -la /tmp/uploads (Make a second ←
            file)

             touch /tmp/uploads/notes-2.txt && ls -la /tmp/uploads

           Allow execution of: 'touch'?

           › 1. Yes, allow once
             2. Always allow run 'touch *' commands in this project
             3. Always allow run 'touch *' commands for this user
             4. No, suggest changes (esc)
        """)
    static let qwenFile = qwen(
        """
          ? WriteFile Writing to /tmp/uploads/notes.txt ←

           1 # Notes

           Apply this change?

           › 1. Yes, allow once
             2. Yes, allow always
             3. No, suggest changes (esc)
        """)
    static let qwenPlan = qwen(
        """
          ? ExitPlanMode Plan: ←

             Free each slot once

              1. Put the file back before the slot is freed
             o open full plan in editor

           Would you like to proceed?

           › 1. Yes, restore previous mode (default)
             2. Yes, and auto-accept edits
             3. Yes, and manually approve edits
             4. No, keep planning (esc)
        """)
    static let qwenHelper = qwen(
        """
          ? Agent Look at the retries ←

             Look at the retries

           Do you want to proceed?

           › 1. Yes, allow once
             2. Always allow use agent "Explore" in this project
             3. No, suggest changes (esc)
        """)
    static func qwenForm(own: String = "  3. Type something...", first: String = "❯") -> String {
        qwen(
            """
              ◆︎ Two questions first.
              ? AskUserQuestion Ask user 2 questions ←

               ▸ Limit   Notes  Submit

               Which limit should the queue use?

               \(first) 1. Three (Recommended)
                    As the server allows
                 2. Five
                    Faster on a good line
               \(own)


               ↑/↓: Navigate | ←/→: Switch tabs | Enter: Select | Esc: Cancel
            """)
    }
    static let qwenTicks = qwen(
        """
             Limit ✓ ▸ Notes  Submit

           What goes in the notes?

           ❯ [ ] 1. The cause
                    Why slots stayed taken
             [ ] 2. The fix
                    What changed
             [ ] 3. Type something...


           ↑/↓: Navigate | ←/→: Switch tabs | Space: Toggle | Enter: Confirm | Esc: Cancel
        """)
    static let qwenSubmit = qwen(
        """
             Limit ✓   Notes ✓ ▸ Submit

           Your answers:
             Limit: Three (Recommended)
             Notes: The cause


           Ready to submit your answers?

           ❯ 1. Submit answers
             2. Cancel

           ↑/↓: Navigate | ←/→: Switch tabs | Enter: Select
        """)
}

private let limit = (
    "Which limit should the queue use?",
    [("Three (Recommended)", "As the server allows"), ("Five", "Faster on a good line")]
)
private let notes = ("What goes in the notes?", [("The cause", "Why slots stayed taken"), ("The fix", "What changed")])
private let long = (
    "How many uploads should the queue run at the same time once a dropped connection no longer frees a slot twice?",
    [
        ("Three (Recommended)", "What the server allows for one account, so nothing is refused"),
        ("Five", "Faster on a good line, but the server refuses the fourth")
    ]
)
private let codexNo = "No, and tell Codex what to do differently"

/// The question is the hook's, its answers are the screen's, and each is picked with the key the screen gives it.
@Test(
    arguments: [
        (
            Shown.codex,
            [run("touch notes-2.txt", "May I add a second one?"), run("touch notes.txt", "May I add a notes file?")],
            "Allow touch notes.txt?", "May I add a notes file?",
            [
                "Yes, proceed": "y", "Yes, and don't ask again for commands that start with touch notes.txt": "p",
                codexNo: "\u{1B}"
            ]
        ),
        (
            Shown.codexNext, [run("touch notes.txt"), run("touch notes-2.txt", "May I add a second one?")],
            "Allow touch notes-2.txt?", "May I add a second one?",
            [
                "Yes, proceed": "y", "Yes, and don't ask again for commands that start with touch notes-2.txt": "p",
                codexNo: "\u{1B}"
            ]
        ),
        (
            Shown.codexEdit,
            [
                ask(
                    "apply_patch",
                    .obj(["command": "*** Begin Patch\n*** Add File: notes.txt\n+The queue\n*** End Patch"]))
            ],
            "Allow writing notes.txt?", nil,
            ["Yes, proceed": "y", "Yes, and don't ask again for these files": "a", codexNo: "\u{1B}"]
        ),
        (
            Shown.qwenCommand, [run("touch /tmp/uploads/notes-2.txt && ls -la /tmp/uploads", "Make a second file")],
            "Allow touch /tmp/uploads/notes-2.txt && ls -la /tmp/uploads?", "Make a second file",
            [
                "Yes, allow once": nil, "Always allow run 'touch *' commands in this project": nil,
                "Always allow run 'touch *' commands for this user": nil, "No, suggest changes": "\u{1B}"
            ]
        ),
        (
            Shown.qwenFile, [ask("Write", .obj(["file_path": "/tmp/uploads/notes.txt", "content": "# Notes"]))],
            "Allow writing notes.txt?", nil,
            ["Yes, allow once": nil, "Yes, allow always": nil, "No, suggest changes": "\u{1B}"]
        ),
        (
            Shown.qwenPlan, [ask("ExitPlanMode", .obj(["plan": "# Free each slot once"]))], PlanAsk.question, nil,
            [
                "Yes, restore previous mode (default)": nil, "Yes, and auto-accept edits": nil,
                "Yes, and manually approve edits": nil, "No, keep planning": "\u{1B}"
            ]
        ),
        (
            Shown.qwenHelper, [ask("Agent", .obj(["description": "Look at the retries", "prompt": "Read it"]))],
            "Allow Agent?", "Look at the retries",
            [
                "Yes, allow once": nil, #"Always allow use agent "Explore" in this project"#: nil,
                "No, suggest changes": "\u{1B}"
            ]
        ),
        (
            Shown.qwenForm(), [form([limit, notes])], limit.0, nil, ["Three (Recommended)": nil, "Five": nil]
        ),
        (Shown.qwenTicks, [form([limit, notes], several: true)], notes.0, nil, [:]),
        (
            Shown.qwenSubmit, [form([limit, notes])], "Ready to submit your answers?",
            "Limit: Three (Recommended)\nNotes: The cause", ["Submit answers": nil, "Cancel": nil]
        ),
        (
            Shown.codexForm, [form([long, notes])], long.0, nil,
            ["Three (Recommended)": nil, "Five": nil, "None of the above": nil]
        )
    ] as [(String, [ToldAsk?], String, String?, KeyValuePairs<String, String?>)])
func aToldQuestionHasItsScreensAnswers(
    _ screen: String, told: [ToldAsk?], question: String, note: String?, answers: KeyValuePairs<String, String?>
) throws {
    let menu = try #require(AgentMenu.read(screen, told: told.compactMap(\.self)))
    #expect(menu.question == question && menu.words.joined(separator: "\n") == note ?? "")
    #expect(menu.labels == answers.map(\.key) && menu.options.map(\.key) == answers.map(\.value) && !menu.isCut)
}

/// A window lower than Qwen Code's chat has a scroll bar at its edge for a moment, which is no part of its words.
@Test(
    arguments: [
        (Shown.qwenCommand, run("touch /tmp/uploads/notes-2.txt && ls -la /tmp/uploads", "Make a second file")),
        (Shown.qwenPlan, ask("ExitPlanMode", .obj(["plan": "# Free each slot once"]))),
        (Shown.qwenForm(), form([limit, notes])),
        (Shown.qwenTicks.replacing(notes.0, with: long.0.replacing(" once", with: " once\n  ")), form([long]))
    ], ["│", "█"])
func aScrollBarIsNotRead(_ shown: (screen: String, told: ToldAsk?), bar: String) throws {
    let told = try #require(shown.told)
    let rows = shown.screen.split(separator: "\n", omittingEmptySubsequences: false)
        .map { $0.padding(toLength: 100, withPad: " ", startingAt: 0) + bar }
    let menu = try #require(AgentMenu.read(shown.screen, told: [told]))
    #expect(AgentMenu.read(rows.joined(separator: "\n"), told: [told]) == menu)
}

/// What an answer means is the hook's too: the screen runs it into the answer, or over several rows.
@Test func aFormsAnswersAreWordedByItsHook() throws {
    for (screen, asked) in [(Shown.codexForm, long), (Shown.qwenForm(), limit)] {
        let told = try #require(form([asked, notes]))
        let menu = try #require(AgentMenu.read(screen, told: [told]))
        #expect(menu.options.prefix(2).map(\.note) == asked.1.map(\.1))
    }
    // Without its hook (another kelpd was told), the rows under what an answer means go on with that.
    let read = try #require(AgentMenu.read(Shown.codexForm))
    #expect(read.question == long.0 && read.labels == ["Three (Recommended)", "Five", "None of the above"])
    #expect(read.options.prefix(2).map(\.note) == long.1.map(\.1) && read.words.isEmpty)
}

/// Words of the user's own go into the row for them: a number moves there in Qwen Code, and in Codex the arrow to its
/// last answer and Tab.
@Test(
    arguments: [
        (Shown.qwenForm(), "3", false), (Shown.qwenForm(own: "❯ 3. > Type something...", first: " "), "3", true),
        (Shown.qwenForm(own: "❯ 3. > Seven at most", first: " "), "3", true),
        (Shown.codexForm, "\u{1B}[A", false), (Shown.codexNotes, "\t", true),
        (Shown.codexNotes.replacing(/(?s)\n +─+\n +› Add notes\n +─+\n.*/, with: "\n\n  tab to add notes"), "\t", false)
    ])
func ownWordsHaveARow(_ screen: String, key: String, typing: Bool) throws {
    let told = try #require(form([limit, long, notes]))
    let menu = try #require(AgentMenu.read(screen, told: [told]))
    #expect(menu.ownWords == key && menu.isTyping == typing)
}

/// A menu that names nothing told isn't shown as the question, and neither is one of two that can't be told apart.
@Test func aMenuNobodyToldOfIsNotTheQuestion() throws {
    let one = try #require(run("touch notes.txt")), other = try #require(run("touch notes-2.txt"))
    #expect(AgentMenu.read(Shown.codexModels, told: [one]) == nil)
    #expect(AgentMenu.read(Shown.qwenCommand, told: [one]) == nil)
    #expect(AgentMenu.read(Shown.codex, told: []) == nil)
    #expect(AgentMenu.read(Shown.codex, told: [one, one])?.question == one.question)   // the same command twice
    // Both begin alike, and the window shows only that.
    let start = String(repeating: "a", count: 90)
    let cut = Shown.codex.replacing("$ touch notes.txt", with: "$ " + start)
    let alike = [run(start + " one"), run(start + " two")].compactMap(\.self)
    #expect(AgentMenu.read(cut, told: alike) == nil && AgentMenu.read(cut, told: [alike[0]]) != nil)
    let alone = try #require(AgentMenu.read(Shown.codex, told: [one]))
    #expect(AgentMenu.read(Shown.codex, told: [one, other])?.isSame(as: alone) == true)
}

/// A command the row cuts is told whole, however the window breaks its lines.
@Test func aLongCommandIsToldWhole() throws {
    let command = """
        cat > notes.md <<'EOF'
        # Upload queue

        - the slot was freed twice
        EOF
        ls -la notes.md && wc -l notes.md
        """
    let told = try #require(run(command, "May I write the notes into the project?"))
    let menu = try #require(AgentMenu.read(Shown.codexLong, told: [told]))
    #expect(menu.command == command && menu.labels == ["Yes, proceed", codexNo])
    #expect(menu.words == ["May I write the notes into the project?"])
}

/// One too long for a card is cut there: what is missing could be anything.
@Test func aCommandTooLongForACardIsCut() throws {
    let command = "echo " + String(repeating: "a", count: 9 << 10), told = try #require(run(command))
    let screen = Shown.codex.replacing("$ touch notes.txt", with: "$ " + String(command.prefix(200)))
    let menu = try #require(AgentMenu.read(screen, told: [told]))
    #expect(menu.isCut && menu.command == nil)
}

/// The screen from the row with `words` on.
private func below(_ words: String, _ screen: String) -> String {
    screen.split(separator: "\n", omittingEmptySubsequences: false).drop { !$0.contains(words) }
        .joined(separator: "\n")
}

/// What a menu is about is in its own dialog: the transcript names other commands, and one that goes on is another.
/// With the dialog's top out of sight, it is the only question told, by what stands right over the answers.
@Test(
    arguments: [
        (Shown.codex, [run("touch notes-2.txt")], false),
        (Shown.codex.replacing("$ touch notes.txt", with: "$ touch notes.txt && ls"), [run("touch notes.txt")], false),
        (Shown.qwenCommand, [run("touch /tmp/uploads/notes-2.txt")], false),
        (below("Reason", Shown.codex), [run("touch notes.txt")], true),
        (below("Reason", Shown.codex), [run("touch notes.txt"), run("touch notes-2.txt")], false),
        (
            below("Description", Shown.codexEdit),
            [ask("apply_patch", .obj(["command": "*** Add File: /tmp/uploads/notes.txt"]))], false
        )
    ] as [(String, [ToldAsk?], Bool)])
func theDialogItselfSaysWhatItAsks(_ screen: String, told: [ToldAsk?], isRead: Bool) {
    #expect((AgentMenu.read(screen, told: told.compactMap(\.self)) != nil) == isRead)
}

/// A question longer than its row is whole under it.
@Test func aLongQuestionIsToldWhole() throws {
    let question = long.0 + " The server refuses the rest.", told = try #require(form([(question, long.1)]))
    let screen = Shown.codexForm.replacing(
        "frees a slot twice?", with: "frees a slot twice? The server refuses the rest.")
    let menu = try #require(AgentMenu.read(screen, told: [told]))
    #expect(menu.question?.hasSuffix("…") == true && menu.words == [question])
}

/// "Allow" and "Deny" stand for the answers to this one time.
@Test(
    arguments: [
        (["Yes, proceed", "Yes, and don't ask again for these files", codexNo], "Yes, proceed", codexNo),
        (["Yes, allow once", "Yes, allow always", "No, suggest changes"], "Yes, allow once", "No, suggest changes"),
        (
            [
                "Yes, just this once", "Yes, and allow this host in the future",
                "No, and block this host in the future",
                codexNo
            ], "Yes, just this once", codexNo
        ),
        (
            ["Yes, restore previous mode (default)", "Yes, and auto-accept edits", "No, keep planning"],
            "Yes, restore previous mode (default)", "No, keep planning"
        ),
        (
            ["Yes, and allow these permissions for this session", "No, continue without permissions"], nil,
            "No, continue without permissions"
        ),
        (["Allow", "Allow git for Session", "Deny"], "Allow", "Deny"),
        (["Always allow: git tag", "Yes, proceed", "Never allow: git tag", "No, reject"], "Yes, proceed", "No, reject")
    ] as [([String], String?, String?)])
func onceIsWhatAllowStandsFor(_ labels: [String], allow: String?, deny: String?) {
    let menu = AgentMenu(options: labels.map { .init(label: $0) })
    #expect(menu.option(for: "allow")?.label == allow && menu.option(for: "deny")?.label == deny)
}

/// What the chat notes of an answer that was picked by its label: allowed or denied.
@Test(arguments: [
    ("Deny", true), ("No, reject", true), ("Never allow: git tag", true), (codexNo, true), ("Quit plan", true),
    ("Allow", false), ("Allow git for Session", false), ("Always allow: git tag", false), ("Yes, proceed", false)
])
func aNoIsToldByItsWords(_ label: String, isNo: Bool) { #expect(AgentMenu.isNo(label) == isNo) }

/// ↩ takes the first answer, or the one that the agent's own form marks as it opens, or none, but never a yes for more
/// than this time, which two of Grok's dialogs have first.
@Test(
    arguments: [
        (
            [
                "Always allow: git tag", "Yes, proceed", "No, reject", "Never allow: git tag",
                "Yes, and don't ask again for anything (always-approve mode)"
            ], nil, "Yes, proceed"
        ),
        (["Yes, allow edits in proj/ and memory for this session", "Yes", "No, reject"], nil, "Yes"),
        (["Yes, and allow these permissions for this session", "No, continue without permissions"], nil, nil),
        (["Yes", "Yes, and don't ask again for `git tag` in this repo (/p)", codexNo], nil, "Yes"),
        (["Allow", "Allow git for Session", "Deny"], nil, "Allow"),
        (["Ask again after a minute", "Run the tests", "Yes"], nil, "Ask again after a minute"),   // a question of its own
        (["Yes", "No"], 1, "No"), (["Yes", "No"], 0, "Yes"), (["Yes", "No"], -1, nil),
        (["Yes", "Always allow: git tag"], 1, "Yes")
    ] as [([String], Int?, String?)])
func returnIsNeverALastingYes(_ labels: [String], marked: Int?, taken: String?) {
    #expect(AgentMenu.start(labels, marked: marked).map { labels[$0] } == taken)
}

/// Qwen Code's settings: its permission hook returns at once, because its menu comes only then, its own tools' ends are
/// heard, and it isn't given the hooks it would warn of. Claude Code's stay as they are.
@Test func qwensHooksOnlyTell() throws {
    func hooks(_ follows: Bool) throws -> JSONValue? {
        try JSONDecoder().decode(JSONValue.self, from: Data(Hooks.settingsJSON(menuFollows: follows).utf8))["hooks"]
    }
    let qwen = try hooks(true), claude = try hooks(false)
    let asks = qwen?["PermissionRequest"]?.array?.first?["hooks"]?.array?.first
    #expect(asks?["command"]?.string == "kelp hook waiting --no-answer" && asks?["timeout"] == nil)
    #expect(claude?["PermissionRequest"]?.array?.first?["hooks"]?.array?.first?["timeout"]?.int == 610)
    #expect(qwen?["Elicitation"] == nil && qwen?["ElicitationResult"] == nil && claude?["Elicitation"] != nil)
    func ends(_ event: String, _ tool: String) throws -> Bool {
        try qwen?[event]?.array?.contains {
            try $0["matcher"]?.string.map { try Regex($0).firstMatch(in: tool) != nil } == true
        } == true
    }
    for tool in ["run_shell_command", "edit", "write_file", "mcp__claude-artifacts__publish_version"] {
        #expect(try ends("PostToolUse", tool), "\(tool)")
    }
    #expect(try !ends("PostToolUse", "read_file") && ends("PostToolUseFailure", "run_shell_command"))
}

/// A long question is cut in its row. In another language it is cut anew, and goes by what the row says now.
@Test func aRowsQuestionIsCutInAnotherLanguageToo() {
    let question = "Which " + String(repeating: "long ", count: 40) + "way?"
    let told = "Какой " + String(repeating: "длинный ", count: 40) + "путь?"
    var session = Session(cwd: "/p", command: "claude", agent: "claude", status: .waiting)
    (session.questions, session.summary) = ([.init(question: question, options: [])], AskLine.short(question))
    let said = session.asks(in: [question: told])
    #expect(said == [question: told, session.summary: String(told.prefix(125)) + "…"])
    #expect(session.asks(in: [:]).isEmpty)
}

/// What Claude Code 2.1.358 reports of the dialog on its screen, as it reported it: of several questions told at once,
/// the one asked now is found by these words. nil where they can't say.
private struct Report: Sendable {
    let ask: ToldAsk?, words: String, isIts: Bool?
    init(_ ask: ToldAsk?, _ words: String, _ isIts: Bool?) { (self.ask, self.words, self.isIts) = (ask, words, isIts) }
}
private let longest = "touch " + String(repeating: "a", count: 780)

@Test(arguments: [
    Report(run("touch notes.txt"), "approve Bash: touch notes.txt", true),
    Report(run("touch notes.txt"), "approve Bash: touch notes-2.txt", false),
    Report(run("touch notes.txt"), "approve Write: /tmp/uploads/notes.txt", false),
    // On one line, however the command is written, but with a space wherever it has one.
    Report(run("cat <<'EOF' > a.txt\n  one\n\n  two\nEOF"), "approve Bash: cat <<'EOF' > a.txt one two EOF", true),
    Report(run("rm -r a b"), "approve Bash: rm -r ab", false),
    // Left out when it is longer than 800 characters.
    Report(run(longest), "approve Bash: " + longest, true),
    Report(run(longest + "a"), "permission prompt", true),
    Report(run(longest), "permission prompt", false),
    Report(ask("Read", .obj(["file_path": "/etc/hosts"])), "approve Read: /etc/hosts", true),
    Report(ask("Read", .obj(["file_path": "/etc/hosts"])), "approve Read: /etc/shells", false),
    Report(ask("Edit", .obj(["file_path": "/tmp/a.txt", "old_string": "a"])), "approve Update: /tmp/a.txt", true),
    Report(ask("Write", .obj(["file_path": "/tmp/a.txt"])), "approve Write: /tmp/a.txt", true),
    Report(ask("Write", .obj(["file_path": "/tmp/a.txt"])), "approve Update: /tmp/a.txt", false),
    Report(ask("WebFetch", .obj(["url": "https://example.com"])), "approve Fetch: https://example.com", true),
    Report(ask("WebSearch", .obj(["query": "swift"])), "approve Web Search", true),
    Report(ask("NotebookEdit", .obj(["notebook_path": "/tmp/a.ipynb"])), "approve Edit Notebook", true),
    Report(ask("Skill", .obj(["skill": "notes"])), "approve Skill", true),
    Report(ask("mcp__notes__add_note", .obj(["text": "a"])), "approve notes - add_note (MCP)", true),
    Report(ask("mcp__my_notes__add_note", .obj(["text": "a"])), "approve my notes - add_note (MCP)", true),
    Report(ask("mcp__notes__add_note", .obj(["text": "a"])), "approve notes - drop_note (MCP)", false),
    Report(ask("ExitPlanMode", .obj(["plan": "1. Look"])), "approve plan", true),
    Report(form([("Which limit?", [("Three", ""), ("Five", "")])]), "answer: Which limit? (Three · Five)", true),
    Report(form([("Which limit?", [("Three", ""), ("Five", "")])]), "answer: Which queue? (One · Two)", false),
    Report(form([("Which limit?", [("Three", ""), ("Five", "")])]), "approve Read: /etc/hosts", false),
    // A tool that no dialog was seen of.
    Report(ask("Monitor", .obj(["command": "tail -f a.log"])), "approve Monitor", nil)
])
private func aReportNamesItsQuestion(_ report: Report) throws {
    #expect(try #require(report.ask).isNamed(by: report.words) == report.isIts)
}

/// A dialog that no hook tells, as behind a gateway, is asked in the words of one that a hook does: its report's own
/// are the terminal's. What isn't known to be a permission stays in the agent's words.
@Test(
    arguments: [
        ("approve Bash: Scripts/test.sh", "Allow Scripts/test.sh?", nil),
        ("approve Bash: " + longest, "Allow \(longest.prefix(119))…?", longest),
        ("approve Read: /etc/hosts", "Allow reading /etc/hosts?", nil),
        ("approve Update: /p/Sources/a.swift", "Allow editing Sources/a.swift?", nil),
        ("approve Write: /p/a b.txt", "Allow writing a b.txt?", nil),
        ("approve Fetch: https://example.com/a", "Allow fetching example.com?", nil),
        ("approve Web Search", "Allow WebSearch?", nil), ("approve plan", PlanAsk.question, nil),
        ("approve my notes - add_note (MCP)", "Allow my_notes: add_note?", nil),
        ("permission prompt", "Needs your permission", nil), ("trust this folder", StartupQuestion.trust, nil),
        ("approve Monitor", "approve Monitor", nil), ("Permission needs input", "Permission needs input", nil),
        (nil, "Needs your permission", nil)
    ] as [(String?, String, String?)])
private func aReportReadsAsItsHookWould(words: String?, summary: String, whole: String?) {
    let asks = ProgramStatus.Report(state: "blocked", kind: "permission", msg: words).asks(in: "/p")
    #expect(asks.summary == summary && asks.whole == whole)
}
