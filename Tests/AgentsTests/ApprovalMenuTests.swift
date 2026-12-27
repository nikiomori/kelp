import Foundation
import Testing

@testable import Agents

private let codexCommand = """
    › Show the current directory
    Would you like to run the following command?

    Environment: local
    Reason: Check the project root.
    $ pwd

    › 1. Yes, proceed (y)
      2. No, and tell Codex what to do differently (esc)

    Press enter to confirm or esc to cancel
    """

private let agyCommand = """
    > Check the current directory
    ● Ran (other command) (ctrl+o to expand)
    Command
    ────────────────────────────────────────────────────────────
    Requesting permission for:
       pwd

    Run this command?
    > 1. Yes, run command
      2. No, cancel

      ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command
    esc to cancel                         Gemini 4 Hydrogen · medium
    """

@Test func codexOneUseChoicesAreDisplayedShortcuts() throws {
    let menu = try #require(ApprovalMenu.parse(agent: "codex", screen: codexCommand))
    #expect(menu.allow == "1. Yes, proceed (y)" && menu.selected == menu.allow)
    #expect(menu.deny == "2. No, and tell Codex what to do differently (esc)")
    #expect(menu.allowKey == "y" && menu.denyKey == "\u{1B}")
    #expect(menu.command == "pwd" && menu.question == nil)

    let standing = "2. Yes, and don't ask again for commands that start with `pwd` (p)"
    let moved = codexCommand.replacing("› 1.", with: "  1.").replacing("  2. No", with: "› \(standing)\n  3. No")
    let other = try #require(ApprovalMenu.parse(agent: "codex", screen: moved))
    #expect(other.selected == standing && other.allow == menu.allow)
    #expect(other.deny == "3. No, and tell Codex what to do differently (esc)")
    #expect(other.allowKey == "y" && other.denyKey == "\u{1B}")
}

@Test func agyUsesTheNumberNotTheCursorOrStandingOffer() throws {
    let menu = try #require(ApprovalMenu.parse(agent: "antigravity", screen: agyCommand))
    #expect(menu.command == "pwd" && menu.question == "Allow pwd?")
    #expect(menu.allow == "1. Yes, run command" && menu.selected == menu.allow)
    #expect(menu.deny == "2. No, cancel" && menu.allowKey == "1" && menu.denyKey == "2")
    let four = agyCommand.replacing("> 1.", with: "  1.").replacing(
        "  2. No, cancel",
        with: """
              2. Yes, and always allow in this conversation for commands that start with 'pwd'
              3. Yes, and always allow for commands that start with 'pwd' (Persist to
            settings.json)
            > 4. No, cancel
            """)
    let other = try #require(ApprovalMenu.parse(agent: "antigravity", screen: four.replacing("\n", with: "\r\n")))
    #expect(other.allow == menu.allow && other.selected == other.deny)
    #expect(other.deny == "4. No, cancel" && other.allowKey == "1" && other.denyKey == "4")
}

@Test func codexPatchNamesOneVisibleFileOnly() throws {
    let patch = """
        Would you like to make the following edits?
        Description: Apply proposed file edits
        Destination: /work/notes.txt
          1. Yes, proceed (y)
          2. Yes, and don't ask again for these files (a)
        › 3. No, and tell Codex what to do differently (esc)
        Press enter to confirm or esc to cancel
        """
    let menu = try #require(ApprovalMenu.parse(agent: "codex", screen: patch))
    #expect(menu.command == nil && menu.question == "Allow editing /work/notes.txt?")
    #expect(menu.selected == menu.deny && menu.allowKey == "y" && menu.denyKey == "\u{1B}")
    for bad in ["unavailable", "/work/…", "/work/a\nDestination: /work/b", "/work/.env"] {
        #expect(ApprovalMenu.parse(agent: "codex", screen: patch.replacing("/work/notes.txt", with: bad)) == nil)
    }
}

@Test func agyFileDecisionsAreNotCommands() throws {
    let read = """
        File access
        ────────────────────────────
        Read: /work/notes.txt
        Reason: outside workspace
        Allow access to this file?
          1. Yes, allow access
        > 2. Yes, and always allow non-workspace access
          3. No, deny access
        ↑/↓ Navigate
        esc to cancel
        """
    let menu = try #require(ApprovalMenu.parse(agent: "antigravity", screen: read))
    #expect(menu.question == "Allow reading /work/notes.txt?" && menu.command == nil)
    #expect(menu.selected == "2. Yes, and always allow non-workspace access")
    #expect(menu.allowKey == "1" && menu.denyKey == "3")
    let edit = """
        Pending edit
        ────────────────────────────
        /work/a b.txt  +1 -1
          1  -  old
          1  +  new
        shift+tab to auto-approve file edits
        Accept this file edit?
        > 1. Yes, accept this change
          2. No, reject this change
        ↑/↓ Navigate · f full diff
        esc to cancel
        """
    let change = try #require(ApprovalMenu.parse(agent: "antigravity", screen: edit))
    #expect(change.question == "Allow editing /work/a b.txt?" && change.command == nil)
    #expect(change.allowKey == "1" && change.denyKey == "2")
    for bad in ["+2 -1", "+1 -1\n… 3 more lines", "+1 -1\n/work/other.txt  +1"] {
        #expect(ApprovalMenu.parse(agent: "antigravity", screen: edit.replacing("+1 -1", with: bad)) == nil)
    }
    let create = """
        Create file
        ────────────────────────────
        /work/new.txt  +1
          1  +  hello
        Allow creation of this file?
        > 1. Yes, allow creation
          2. No, deny creation
        ↑/↓ Navigate · tab Amend · f full diff
        esc to cancel
        """
    let write = try #require(ApprovalMenu.parse(agent: "antigravity", screen: create))
    #expect(write.question == "Allow writing /work/new.txt?" && write.command == nil)
    #expect(write.allowKey == "1" && write.denyKey == "2")
}

@Test func partialUnknownOrAmbiguousMenusStayInTheTerminal() {
    for bad in [
        codexCommand.replacing("› 1.", with: "1."), codexCommand.replacing("  2.", with: "› 2."),
        codexCommand.replacing("(y)", with: "(a)"), codexCommand.replacing("(esc)", with: ""),
        codexCommand.replacing("Yes, proceed", with: "Yes, always proceed"),
        codexCommand.replacing("$ pwd", with: "Permission rule: network\n$ pwd"),
        codexCommand.replacing("$ pwd", with: "$ pwd\nrm file"), codexCommand + "\n" + codexCommand,
        codexCommand.replacing("Would you like to run the following command?", with: "Do you trust this folder?"),
        codexCommand + "\n›", agyCommand
    ] { #expect(ApprovalMenu.parse(agent: "codex", screen: bad) == nil) }
    for bad in [
        agyCommand.replacing("pwd", with: "pwd\n  && echo not-pwd"), agyCommand.replacing("pwd", with: "pwd…"),
        agyCommand.replacing("Run this command?", with: "Approve this plan?"),
        agyCommand.replacing("Run this command?", with: "Allow administrator elevation?"),
        agyCommand.replacing("Yes, run command", with: "Yes, allow for this conversation"),
        agyCommand.replacing("2. No, cancel", with: "3. No, cancel"), agyCommand.replacing("No, cancel", with: "No"),
        agyCommand.replacing("> 1.", with: "1."), agyCommand.replacing("2. No", with: "> 2. No"),
        agyCommand + "\n" + agyCommand, agyCommand + "\n>\n? for shortcuts", codexCommand
    ] { #expect(ApprovalMenu.parse(agent: "antigravity", screen: bad) == nil) }
    #expect(ApprovalMenu.parse(agent: "other", screen: agyCommand) == nil)
}

@Test(arguments: [
    "", "  ", "pwd\nother", "pwd\rfoo", "pwd\u{0}", "pwd\u{202e}", "pwd ...", "pwd …", "[truncated]",
    "cat .env.local", "gh auth login", "cat ~/.ssh/id_ed25519", "printenv API_KEY", "echo $BOT_TOKEN",
    "git credential fill", "curl https://user:pass@example.org", "sudo pwd", "Do you trust this project?"
])
func incompleteOrSensitiveActionsStayLocal(_ text: String) {
    #expect(!ApprovalMenu.isComplete(text))
}
