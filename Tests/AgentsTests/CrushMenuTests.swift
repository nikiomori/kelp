import Agents
import Testing

/// Crush's dialogs, as its terminal drew them.
private enum Crush {
    /// The chat goes on beside the box, on both sides.
    static let command = """
         │ Look at the upload queue                                                        ╱╱╱╱╱╱╱╱╱╱╱╱
           ● Bash Write down the findings                                                   Charm™
             touch notes.txt && ec╭──────────────────────────────────────────────────────╮load queue
                                  │ Permission Required ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
           Requesting permission..│                                                      │main
                                  │ Tool bash                                            │/tmp/uploads
           │ │                    │ Path reports                                         │
                                  │ Desc Write down the findings, one for each upload    │Stand-in
                                  │     that failed                                      │0% (20) $0.00
                                  │                                                      │
                                  │                                                      │dified Files ───
                                  │   echo "a slot stays taken" >> notes.txt && cat      │
                                  │   notes.txt | sort │ head                            │ne
                                  │                                                      │
                                  │                                                      │Ps ─────────────
                                  │             Allow      Allow for Session      Deny   │
                                  │                                                      │ne
                                  │ ←/→ choose • enter confirm • esc deny                │
                                  ╰──────────────────────────────────────────────────────╯ills ───────────
           > Processing...
        """
    /// Longer than its box, which has a scroll bar then.
    static let long = """
        ╭──────────────────────────────────────────────────────────╮
        │ Permission Required ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
        │                                                          │
        │ ⚠ Potentially dangerous: writes over a file              │
        │                                                          │
        │ Tool bash                                                │
        │ Path .                                                   │
        │                                                          │
        │                                                        ┃ │
        │   touch notes.txt && for i in 1 2 3; do echo "queue    ┃ │
        │   slots stay taken after a failed upload" >> notes.    ┃ │
        │   txt; done && ls -la && echo one && echo two && echo  │ │
        │                                                          │
        │        Allow      Allow touch for Session      Deny      │
        │ ←/→ choose • enter confirm • esc deny …                  │
        ╰──────────────────────────────────────────────────────────╯
        """
    static let write = """
                 ╭─────────────────────────────────────────────────────────────────────╮
         I will w│ Permission Required ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
                 │                                                                     │
         ● Write │ Tool write                                                          │
                 │ File queue-notes.md                                                 │
                 │                                                                     │
                 │  …  …   @@ -1,0 +1,3 @@                                             │
                 │     1 + # Notes                                                     │
                 │     2 +                                                             │
                 │     3 + A slot stays taken after a failed upload.                   │
                 │                                                                     │
                 │                            Allow      Allow for Session      Deny   │
                 │                                                                     │
         > Brrrrr│ ←/→ choose • enter confirm • esc deny • shift+←↓↑→ scroll …         │
                 ╰─────────────────────────────────────────────────────────────────────╯
        """
    /// Its answers go below each other when they don't fit, and the longest on two rows.
    static let page = """
        ╭──────────────────────────────────────────────╮
        │ Permission Required ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
        │                                              │
        │ Tool fetch                                   │
        │ Path .                                       │
        │                                              │
        │                                              │
        │   https://documentation.uploads.example.co   │
        │   m/docs/queue/retry                         │
        │                                              │
        │                                              │
        │                    Allow                     │
        │    Allow documentation.uploads.example… for  │
        │                  Session                     │
        │                     Deny                     │
        │                                              │
        │ ←/→ choose • enter confirm • esc deny        │
        ╰──────────────────────────────────────────────╯
        """
    /// Over a terminal that its agent types in, whose frame is the last one on the screen.
    static let terminal = """
           I type the name.     ╭────────────────────────────────────────────────────╮
                                │ Permission Required ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
           ● Terminal Write ID a│                                                    │
                                │ Tool terminal                                      │
           Requesting permission│ Path .                                             │
                                │ Desc Type into the running terminal                │
         ╭──────────────────────│ Mode typing into a running interactive terminal    │
         │ $ make release       │                                                    │
         │ Your name:           │   Type into the interactive terminal running       │
         │                      │   "make release": "Ann [keys: enter]"              │
         │                      │                                                    │
         │                      │         Allow      Allow for Session      Deny     │
         │                      │                                                    │
         │                      │ ←/→ choose • enter confirm • esc deny              │
         │                      ╰────────────────────────────────────────────────────╯
         │                                                                    │
         ╰────────────────────────────────────────────────────────────────────╯
           > Working...
         :::
         :::
        """
    static let server = """
        ╭──────────────────────────────────────────────────────────╮
        │ Permission Required ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
        │                                                          │
        │ Tool Tracker → Create Issue                              │
        │ Path .                                                   │
        │                                                          │
        │   { "title": "Slots stay taken" }                        │
        │                                                          │
        │                 Allow      Allow for Session      Deny   │
        │                                                          │
        │ ←/→ choose • enter confirm • esc deny                    │
        ╰──────────────────────────────────────────────────────────╯
        """
    static let folder = """
          ╱╱╱╱╱╱  ▀▀▀▀▀▀▀ ▀   ▀  ▀▀▀  ▀▀▀▀  ▀   ▀ ╱╱╱╱╱╱╱╱╱╱╱╱

          Would you like to initialize this project?

            /tmp/uploads

          When I initialize your codebase I examine the project and
          put the result into an AGENTS.md file which serves as
          general context.

          You can also initialize anytime via ctrl+p.

          Would you like to initialize now?

            Yep!     Nope

         ctrl+c quit • ctrl+g more
        """
}

@Test(
    arguments: [
        (
            Crush.command, "Write down the findings, one for each upload that failed", "Allow for Session", ["reports"],
            #"echo "a slot stays taken" >> notes.txt && cat\#nnotes.txt | sort │ head"#
        ),
        (
            Crush.long, "Allow Bash?", "Allow touch for Session", ["⚠ Potentially dangerous: writes over a file"],
            """
            touch notes.txt && for i in 1 2 3; do echo "queue
            slots stay taken after a failed upload" >> notes.
            txt; done && ls -la && echo one && echo two && echo
            """
        ),
        (Crush.write, "Allow writing queue-notes.md?", "Allow for Session", [], nil),
        (
            Crush.page, "Allow fetching documentation.uploads.example.com?",
            "Allow documentation.uploads.example… for Session",
            ["https://documentation.uploads.example.com/docs/queue/retry"], nil
        ),
        (
            Crush.server, "Allow Tracker → Create Issue?", "Allow for Session", [#"{ "title": "Slots stay taken" }"#],
            nil
        ),
        (
            Crush.terminal, "Allow terminal?", "Allow for Session",
            ["Type into the interactive terminal running", #""make release": "Ann [keys: enter]""#], nil
        )
    ] as [(String, String, String, [String], String?)])
func crushsPermissionIsRead(
    _ screen: String, question: String, forSession: String, words: [String], command: String?
) throws {
    let menu = try #require(AgentMenu.read(screen))
    #expect(menu.question == question)
    #expect(menu.labels == ["Allow", forSession, "Deny"] && menu.options.map(\.key) == ["a", "s", "d"])
    #expect(menu.words == words)
    // The box may show less of a command than there is, with nothing to say so.
    #expect(menu.command == command && menu.isCut == (command != nil))
    #expect(menu.isNoCommand == (command == nil))   // so no other question's is shown for it
    #expect(menu.option(for: "allow")?.key == "a" && menu.option(for: "deny")?.key == "d")
    // It isn't always reported, and nothing is pressed over it.
    #expect(AgentMenu.crushs(untold: screen) == menu && AgentMenu.wayToCrushsField(on: screen + "\n :::") == nil)
}

@Test func whatCrushAsksInANewFolderIsRead() throws {
    let menu = try #require(AgentMenu.read(Crush.folder))
    #expect(AgentMenu.crushs(untold: Crush.folder) == menu)
    #expect(menu.question == "Would you like to initialize this project?")
    #expect(menu.labels == ["Yep!", "Nope"] && menu.options.map(\.key) == ["y", "n"])
    #expect(
        menu.words == [
            "When I initialize your codebase I examine the project and put the result into an AGENTS.md file which "
                + "serves as general context."
        ])
}

/// What was said in the chat, a dialog of another kind, and a page too long to be shown whole.
@Test(arguments: [
    "  Permission Required\n\n  Tool bash\n\n     Allow      Allow for Session      Deny\n\n  ←/→ choose • esc deny",
    Crush.server.replacing("Permission Required", with: "Switch Model       "),
    Crush.server.replacing(#"taken" }      "#, with: #"taken" }    ┃ "#),
    "  Would you like to initialize now?\n\n    Yep!     Nope"
])
func whatOnlyLooksLikeCrushsIsNone(_ screen: String) {
    let menu = AgentMenu.read(screen)
    #expect(menu == nil || menu?.isCut == true && menu?.command == nil)   // which only its terminal answers
}
