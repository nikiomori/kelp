import Agents
import Testing

/// fx's dialogs, as its terminal drew them, in a window of less width.
private enum FxDialogs {
    static let command = """
        ┃ Remove it

        ● Running rm, echo

        ──────────────────────────────────────────────────────────────────────────────
          Permission needed · Choose one                                     Command

          Would you like to run the following command?
          Reason: This command may make a network request to example.com.
          $ # runs in your shell (/bin/zsh)
            rm -f notes.txt &&
            curl -O https://example.com/notes.txt

          ❯ 1. Yes
            2. Yes, and don't ask again for this exact command
            3. No

        ──────────────────────────────────────────────────────────────────────────────
        1–3 choose now    ↑↓ options    tab amend    enter confirm    esc cancel
        """
    static let long = """
        ──────────────────────────────────────────────────────────────────────────────
          Permission needed · Choose one                                     Command
          Would you like to run the following command?


          $ # runs in your shell (/bin/zsh)
            for i in 1 2 3; do
              echo "queue $i"
            1. Yes
            2. Yes, and don't ask again for this exact command
          ❯ 3. No
        ──────────────────────────────────────────────────────────────────────────────
          1–3 choose now    ↑↓ options    wheel scroll    enter confirm    esc cancel
        """
    static let edit = """
        ┃ Edit it

        ──────────────────────────────────────────────────────────────────────────────
              1 - struct Queue { var files: [String] = [] }
              1 + struct Queue { var files: [String] = ["a"] }
        ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄
          Permission needed · Review change                            Edit · +1  -1

          Sources/Upload/Queue.swift  ·  Apply this change?

          ❯ 1  Apply once
            2  Apply + allow workspace file access for this session
            3  Don't apply

        ──────────────────────────────────────────────────────────────────────────────
          1–3 choose now    ↑↓ options    tab amend    enter confirm    esc cancel
        """
    static let server = """
        ──────────────────────────────────────────────────────────────────────────────
          Subagent tests needs permission                                    MCP tool

          Allow this MCP tool call?
          Reason: This MCP tool needs approval before fx can send the request.
          tracker.create · Arguments for this request: {"title":"Slots stay taken"}

          ❯ 1. Allow once
            2. Allow this MCP tool for this session
            3. Deny

        ──────────────────────────────────────────────────────────────────────────────
        1–3 choose now    ↑↓ or tab options    enter confirm    esc cancel
        """
    static let question = """
        ┃ Ask me two

        ──────────────────────────────────────────────────────────────────────────────
          A slot can be given back at once, or
          after the file.

          Which order?

            1) As it was                     The order they came in, which
                                             most people know
            2) By size, the small ones first The first are through soon
               of all
            3) Other

        ──────────────────────────────────────────────────────────────────────────────
        1–3 choose now    ↑↓ options    tab questions    enter answer    esc cancel
        """
    static let narrow = """
        ──────────────────────────────────────────
          Which order?

            1) As it was
               The order they came in, which most
               people know
            2) By size
               The first are through soon
            3)
        ──────────────────────────────────────────
        shift+↑↓ options · enter answer · esc cancel
        """
}

private let answers = ["Yes", "Yes, and don't ask again for this exact command", "No"]
private let changes = ["Apply once", "Apply + allow workspace file access for this session", "Don't apply"]
private let toRun = "Would you like to run the following command?"
private let reason = "Reason: This command may make a network request to example.com."
private let fetched = "rm -f notes.txt &&\ncurl -O https://example.com/notes.txt"

@Test(
    arguments: [
        (FxDialogs.command, toRun, answers, [reason], (fetched, false)),
        // Fewer keys are told in a narrow window, and not that there is more of a command.
        (
            FxDialogs.command.replacing("↑↓ options    tab amend    ", with: ""), toRun, answers, [reason],
            (fetched, true)
        ),
        (FxDialogs.long, toRun, answers, [], ("for i in 1 2 3; do\n  echo \"queue $i\"", true)),
        (FxDialogs.edit, "Allow editing Sources/Upload/Queue.swift?", changes, [], nil),
        (
            FxDialogs.edit.replacing("Edit · +1  -1", with: "Write · +1   "),
            "Allow writing Sources/Upload/Queue.swift?", changes, [], nil
        ),
        (
            FxDialogs.server, "Allow this MCP tool call?",
            ["Allow once", "Allow this MCP tool for this session", "Deny"],
            [
                "Subagent tests needs permission",
                "Reason: This MCP tool needs approval before fx can send the request.",
                #"tracker.create · Arguments for this request: {"title":"Slots stay taken"}"#
            ], nil
        )
    ] as [(String, String, [String], [String], (String, isCut: Bool)?)])
func fxsPermissionIsRead(
    _ screen: String, question: String, answers: [String], words: [String], command: (String, isCut: Bool)?
) throws {
    let menu = try #require(AgentMenu.read(screen, of: "fx"))
    #expect(menu.question == question && menu.words == words)
    #expect(menu.labels == answers && menu.options.map(\.key) == ["1", "2", "3"])
    #expect(menu.option(for: "allow")?.key == "1" && menu.option(for: "deny")?.key == "3")
    #expect(menu.command == command?.0 && menu.isCut == (command?.isCut == true))
    #expect(menu.isNoCommand == (command == nil) && !menu.isForm)
}

@Test func fxsQuestionIsRead() throws {
    let menu = try #require(AgentMenu.read(FxDialogs.question, of: "fx"))
    #expect(menu.question == "Which order?" && menu.isNoCommand && menu.isForm)
    #expect(menu.words == ["A slot can be given back at once, or after the file."])
    #expect(menu.labels == ["As it was", "By size, the small ones first of all"])
    #expect(
        menu.options.map(\.note) == ["The order they came in, which most people know", "The first are through soon"])
    #expect(menu.options.map(\.key) == ["1", "2"] && menu.ownWords == "3" && !menu.isTyping)

    let narrow = try #require(AgentMenu.read(FxDialogs.narrow, of: "fx"))
    #expect(narrow.labels == ["As it was", "By size"] && narrow.options.map(\.note) == menu.options.map(\.note))
    #expect(narrow.ownWords == "3" && narrow.isTyping)
}

/// The keys under a question say whether it takes words now, or by what they leave out. Where they have no room for
/// that, words are the terminal's.
@Test(
    arguments: [
        (72, "↑↓ options · tab questions · enter answer · esc cancel   Question 1 of 2", "3", false),
        (72, "tab questions · enter answer · esc cancel                Question 1 of 2", "3", true),
        (90, "shift+↑↓ options · tab questions · enter answer · esc cancel               Question 1 of 2", "3", true),
        (70, "tab questions · enter answer · esc cancel              Question 1 of 2", nil, false),
        (57, "enter answer · esc cancel                 Question 1 of 2", nil, false),
        (41, "enter answer · esc cancel             1/2", nil, false),
        (38, "↑↓ options · enter answer · esc cancel", "3", false), (38, "enter answer · esc cancel", "3", true),
        (37, "enter answer · esc cancel", nil, false)
    ] as [(Int, String, String?, Bool)])
func whetherFxTakesWordsIsRead(_ width: Int, keys: String, own: String?, isTyping: Bool) throws {
    let rule = String(repeating: "─", count: width), answers = "  Which order?\n\n    1) Old\n    2) New\n    3)"
    let menu = try #require(AgentMenu.read("\(rule)\n\(answers)\n\(rule)\n\(keys)", of: "fx"))
    #expect(menu.labels == ["Old", "New"] && menu.ownWords == own && menu.isTyping == isTyping)
}

/// Of these a part is out of sight, so they are left to the terminal.
@Test(arguments: [
    FxDialogs.question.replacing("    3) Other", with: "    ↓ 2 more"),
    FxDialogs.question.replacing("Which order?", with: "Which order do…"),
    FxDialogs.long.replacing("  $ # runs in your shell (/bin/zsh)\n", with: "")
])
func whatFxCutsIsLeftToItsTerminal(_ screen: String) throws {
    let menu = try #require(AgentMenu.read(screen, of: "fx"))
    #expect(menu.isCut && menu.command == nil && menu.isNoCommand)
}

@Test func anAnswerGivenToFxIsNoQuestion() {
    let given = "  1) Which order?\n     New\n  2) Which name?\n     Line\n\n  Noted.\n\n┃\n\nask · stand-in"
    #expect(AgentMenu.read(given, of: "fx") == nil)
}
