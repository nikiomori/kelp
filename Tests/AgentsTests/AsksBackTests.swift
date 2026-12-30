import Agents
import Testing

/// What agents ask before they do what a command says, and the lists that other commands open, as their terminals drew
/// them over a chat.
private enum Shown {
    static let ompDrop = """
         Is the queue whole?
        ╭─ Drop goal? ─────────────────────────────────────────────────────────────╮
        │                                                                          │
        │ This removes the goal record. Accumulated usage stays in the session log.│
        │                                                                          │
        │  ❯ Yes                                                                   │
        │    No                                                                    │
        │                                                                          │
        │ ↑/↓ navigate  ⏎ select  ⎋ cancel                                         │
        │                                                                          │
        ╰──────────────────────────────────────────────────────────────────────────╯
        """
    static let ompDelete = ompDrop.replacing("─ Drop goal? ─", with: "─ Delete Session ─")
    static let ompMove = ompDrop.replacing("─ Drop goal? ─", with: "─ Create directory? ─")
        .replacing(/This removes.*log\./, with: #""nowhere" does not exist. Create it?"#)
    static let ompGoal = """
         Is the queue whole?
        ╭─ Goal: Keep the queue whole (active) ─────────╮
        │                                               │
        │                                               │
        │  ❯ Show details                               │
        │    Pause                                      │
        │    Drop                                       │
        │                                               │
        │ ↑/↓ navigate  ⏎ select  ⎋ cancel              │
        │                                               │
        ╰───────────────────────────────────────────────╯
        """
    static let codexNew = """
        › And again

        • Shall I go on with the tests?

          Where should the new conversation run?

        › 1. Use current Git worktree  Keep using the current working directory
          2. Create new Git worktree   Create a separate checkout of this repository in another directory

          enter select · esc back
        """
    static let codexModel = """
        › And again

        • Shall I go on with the tests?

          Select Model and Effort

        › 1. GPT-6.3 Astra   Our most capable and intuitive model.
          2. GPT-6.2 Sol     Fast, go-to model for coding and everyday work.

          enter select · esc back
        """
    /// Codex's box lies over the conversation, whose words go on at both of its sides, and its field stays under it.
    static let codexDelete = """
        › 1. the queue

        ▸ Worked for 53s • 6:56
                                  Delete this session?
        • Shall I go on with it?  Also deletes subagents and saved side chats. Cannot be undone.        or not

                                › 1. No, keep this session                     Return to the current
                                                                               session
                                  2. Yes, delete and return to command center  Permanently delete this
          its tests                                                            session now

                                  enter select · esc back

          1 background terminal running · /ps to view · /stop to close

        › Ask Codex to do anything

          stand-in default · /tmp/uploads · And again
        """
    /// In a narrow window it leaves two columns at each side.
    static let codexNarrow = """
          The queue keeps what failed, and the slot is free only
          once its file is back in its place, which is why the
                                                                  he
            Archive this session?
            Are you sure? This will archive the current session

                                                                  .
          › 1. No, don't archive  Return to the current session
            2. Yes, archive       Archive this session now

            enter select · esc back
        """
    /// While a goal's turn goes on.
    static let codexGoal = """
          them again and goes on where it was. What was sent already is left out, and
          th                                                                        of
          it  Replace goal?                                                         at
          wa  New objective: Another thing

          Th                                                                        f
          th› 1. Replace current goal  Set the new objective and start it now       d
          th  2. Cancel                Keep the current goal                        of
          it                                                                        at
          wa  enter select · esc back

        • Goal active Objective: Is it whole?

            ▸ Running sleep 25; echo looked

        • Working (9s • esc to interrupt) · 1 background terminal running · /ps to view…

        › Ask Codex to do anything
        """
    static let claudeModel = """
        ❯ Is it whole?

        ⏺ Shall I go on with the tests?

        ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔ Kept model as Opus 5.6 (default) ▔
          Switch model?
          Your next response will be slower and use more tokens

          ❯ 1. Yes, switch to Haiku 5.5
            2. No, go back

          enter to confirm · esc to cancel
        """
    static let claudeModels = """
        ⏺ Shall I go on with the tests?

        ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔
          Select model
          Your pick is the default for new sessions.

          ❯ 1. Default (recommended) ✔  Use the default model (currently Opus 5.6)
            2. Haiku                    Haiku 5.5 · Fastest for quick answers

          ↑/↓ to navigate · s to use this session only · enter to save · esc to cancel
        """
    static let claudeExit = """
        ⏺ Shall I go on with the tests?

        ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔
          Background work is running

          ❯ 1. Exit and stop tasks
            2. Move to background and exit
            3. Stay

          enter to confirm · esc to cancel
        """
    static let grokFork = """
             I look.                                                                 7:04 AM
            ◆ Running sleep 600 13s                                  10s ⇣20 [↓][stop]
          ┃
          ┃  Run this fork in an isolated git worktree?
          ┃
          ┃  1 (○) Yes              Fork in a new isolated git worktree
          ┃  2 (○) No               Fork in the current cwd
          ┃  3 (○) Always worktree  Use worktree and stop asking (reset in config.toml)
          ┃
          ┃  ↑/↓ navigate · y copy                                            Enter:submit
          ┃
          Tab:next answer  │  Esc:scrollback  │  Shift+x:dismiss
        """
    static let piTrust = """
         Shall I go on with the tests?

        ──────────────────────────────────────────────────────
         Project trust
         /tmp/uploads

         Saved decision: none

         →   Trust
             Do not trust

         ↑↓ navigate  enter save  escape/ctrl+c cancel
        ──────────────────────────────────────────────────────
        """
    /// Qwen Code's box has a frame, and its field stays under it with a sign that a menu's cursor has too.
    static let qwenInit = """
          > Look a╭──────────────────────────────────────────────────────────╮is it whole?
            (Queue│                                                          │
                  │  A QWEN.md file already exists in this directory. Do     │
          ◆ Shall │  you want to regenerate it?                              │
                  │                                                          │ts?
          > /init │  › 1. Yes                                                │
                  │    2. No                                                 │
                  │                                                          │
          ────────╰──────────────────────────────────────────────────────────╯────────────
          ❯
          ────────────────────────────────────────────────────────────────────────────────
        """
    /// In a narrow window it goes right across.
    static let qwenNarrow = """
          ◆ Shall I go on with the tests?
          ╭──────────────────────────────────────────────────────────╮
          │                                                          │
          │  A QWEN.md file already exists in this directory. Do     │
          │  you want to regenerate it?                              │
          │                                                          │
          │  › 1. Yes                                                │
          │    2. No                                                 │
          │                                                          │
          ╰──────────────────────────────────────────────────────────╯
          ❯
          ────────────────────────────────────────────────────────────
        """
    /// Its answers stand side by side, which no menu is.
    static let kiloAwake = """
          ┃  And again
          ┃
             Again.

                        Keep this computer awake while Kilo agents work?     esc
                        Keep Awake prevents system sleep while Kilo sessions are
                        running.
             A slot i                                           Cancel  Confirm  ack in the queue, and so
             it is taken twice.
          ┃
          ┃  Code  · Stand-in Stand-in
        """
}

private let qwenAsks = "A QWEN.md file already exists in this directory. Do you want to regenerate it?"

/// The question is the dialog's own, never one of the conversation's over it or beside it, and so are the words under
/// it and the answers' notes.
@Test(
    arguments: [
        (
            "omp", Shown.ompDrop, "Drop goal?", ["*Yes", "No"],
            ["This removes the goal record. Accumulated usage stays in the session log."]
        ),
        (
            "omp", Shown.ompDelete, "Delete Session", ["*Yes", "No"],
            ["This removes the goal record. Accumulated usage stays in the session log."]
        ),
        ("omp", Shown.ompMove, #""nowhere" does not exist. Create it?"#, ["*Yes", "No"], []),
        (
            "codex", Shown.codexNew, "Where should the new conversation run?",
            ["*Use current Git worktree", "Create new Git worktree"], []
        ),
        (
            "codex", Shown.codexDelete, "Delete this session?",
            ["*No, keep this session", "Yes, delete and return to command center"],
            ["Also deletes subagents and saved side chats. Cannot be undone."]
        ),
        (
            "codex", Shown.codexNarrow, "Archive this session?", ["*No, don't archive", "Yes, archive"],
            ["Are you sure? This will archive the current session"]
        ),
        (
            "codex", Shown.codexGoal, "Replace goal?", ["*Replace current goal", "Cancel"],
            ["New objective: Another thing"]
        ),
        (
            "claude", Shown.claudeModel, "Switch model?", ["*Yes, switch to Haiku 5.5", "No, go back"],
            ["Your next response will be slower and use more tokens"]
        ),
        (
            "claude", Shown.claudeExit, nil, ["*Exit and stop tasks", "Move to background and exit", "Stay"],
            ["Background work is running"]
        ),
        (
            "grok", Shown.grokFork, "Run this fork in an isolated git worktree?", ["Yes", "No", "Always worktree"], []
        ),
        (
            "pi", Shown.piTrust, nil, ["*Trust", "Do not trust"],
            ["Project trust /tmp/uploads", "Saved decision: none"]
        ),
        ("qwen", Shown.qwenInit, qwenAsks, ["*Yes", "No"], []),
        ("qwen", Shown.qwenNarrow, qwenAsks, ["*Yes", "No"], []),
        ("kilo", Shown.kiloAwake, "/caffeinate", [], [])
    ] as [(String, String, String?, [String], [String])])
func whatACommandMakesAnAgentAskIsRead(
    agent: String, screen: String, question: String?, answers: [String], words: [String]
) throws {
    let menu = try #require(AgentMenu.asked(after: "/caffeinate", on: screen, of: agent))
    #expect(menu.question == question && menu.words == words && (menu.isTerminals || menu.isNoCommand))
    #expect(menu.options.map { ($0.marked ? "*" : "") + $0.label } == answers)
    if screen == Shown.codexDelete { #expect(menu.options.first?.note == "Return to the current session") }
}

/// The frame of a permission is titled with less than the command in it, which the row says then.
@Test func aPermissionIsNotAskedByItsTitle() {
    let screen = Shown.ompDrop.replacing("Drop goal?", with: "Allow tool: bash")
        .replacing(/Yes|No\ /) { $0.output == "Yes" ? "Approve" : "Deny " }
    #expect(AgentMenu.read(screen, of: "omp")?.labels == ["Approve", "Deny"])
    #expect(AgentMenu.read(screen, of: "omp")?.question == nil)
}

/// A list to choose from asks nothing, whatever the conversation over it asked last.
@Test(arguments: [("omp", Shown.ompGoal), ("codex", Shown.codexModel), ("claude", Shown.claudeModels)])
func aListThatACommandOpensAsksNothing(agent: String, screen: String) {
    #expect(AgentMenu.read(screen, of: agent) != nil && AgentMenu.asked(after: "/goal", on: screen, of: agent) == nil)
}
