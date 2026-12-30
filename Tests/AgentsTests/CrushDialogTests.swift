import Testing

@testable import Agents

// What Crush has of its own over its field, as its terminal drew it.

private enum Dialog {
    static let compact = """
           ◇ Stand-in via Stand-in in 0s • 13:26 ────────────────────────────────────
                                 ╭────────────────────────────────────────────────────╮ Modified Files ───────
                                 │ Compact (Preview First) ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
                                 │                                                    │ None
                                 │ Optional tell the checkpoint what to emphasize.    │
                                 │                                                    │ LSPs ─────────────────
                                 │ Instructions optional                              │
                                 │ > e.g. "focus on the failing tests"                │ None
                                 │                                                    │
                                 │ enter confirm • esc exit • ↓/tab next              │ MCPs ─────────────────
                                 ╰────────────────────────────────────────────────────╯
           > Ready for instructions
         :::
         :::
        """
    /// Over the chat of a narrow window.
    static let commands = """
               ╭────────────────────────────────────────────────────────────────────╮
           I we│ Commands ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
               │                                                                    │
           ◇ St│ > Type to filter                                                   │────
               │                                                                    │
               │ Compact (Preview First)                                           ┃│
               │ Notification Style                                                ┃│
               │                                                                    │
           > Re│ enter confirm • esc exit • ↑/↓ choose                              │
         :::   ╰────────────────────────────────────────────────────────────────────╯
         :::
        """
    static let quit = """
                                                   ╭────────────────────────────────╮
                                                   │                                │           None
                                                   │ Are you sure you want to quit? │
                                                   │                                │           LSPs ──────────
                                                   │         Yep!       Nope        │
                                                   │                                │           None
                                                   ╰────────────────────────────────╯
           > Ready...
         :::
         :::
        """
    static let modes = """
         ╭─ Mode ───────────────────────────────────────────────────────╮
         │                                                              │                       None
         │   NORMAL MODE                                             1  │
         │ ▌ PLAN MODE ✓                                             2  │
         │                                                              │
         ╰──────────────────────────────────────────────────────────────╯
          ▲ PLAN  Plan with Crush before generating any code.
        """
    /// The keys are in its chat.
    static let chat = """
           And this.

           ◇ Stand-in via Stand-in in 0s • 14:43 ────────────────────────────────────

         ::: Ready...
         :::
         :::

          ▼ NORMAL   tab focus editor • shift+tab mode • ctrl+p commands • ↑↓ scroll
        """
    /// What a narrow window shows over the chat after ⌃D, and a box that the agent wrote.
    static let details = """
           Charm™ CRUSH ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱  main ~/p/t/k/uploads • 0% • ctrl+d close
         ╭──────────────────────────────────────────────────────────────────────────────────────╮
         │ Upload queue                                                                         │
         │                                                                                      │
         │ ◇ Stand-in via Stand-in                                                              │
         ╰──────────────────────────────────────────────────────────────────────────────────────╯
           ╭─ Queue ──────╮
           │ three slots  │
           ╰──────────────╯
           > Ready...
         :::
         :::
        """
    /// A program in a terminal over the field, which is the user's to type in.
    static let program = """
           ● Terminal Start make release
         ╭──────────────────────────────────────────────────────────╮  None
         │ $ make release                          user ● running  │
         │ Your name:                                               │  LSPs ───────────
         ╰──────────────────────────────────────────────────────────╯
           > Thinking...
         :::
         :::
        """
    /// The same in a window so low that it covers the field, or over the whole of any.
    static let lowProgram = String(program.prefix { $0 != ">" })
}

/// It is told by its title, and left to the terminal, where Esc closes it.
@Test(arguments: [
    (Dialog.compact, "Compact (Preview First)"), (Dialog.commands, "Commands"), (Dialog.modes, "Mode"),
    (Dialog.quit, "Are you sure you want to quit?"), (Dialog.chat, nil), (Dialog.details, nil)
])
func aDialogOfCrushsIsToldByItsTitle(_ screen: String, title: String?) {
    let menu = AgentMenu.crushs(untold: screen)
    #expect(menu?.question == title && menu?.isTerminals != false && menu?.wayOut == title.map { _ in "\u{1B}" })
}

/// A click on the last row of its field gives that the keys. The details close first, and nothing is pressed while it
/// asks something.
@Test(arguments: [
    (Dialog.chat, "\u{1B}[<0;2;7M\u{1B}[<0;2;7m"), (Dialog.details, "\u{04}"), (Dialog.compact, nil),
    (Dialog.commands, nil), (Dialog.quit, nil), (Dialog.modes, nil)
])
func crushsFieldGetsTheKeysBack(_ screen: String, way: String?) {
    #expect(AgentMenu.wayToCrushsField(on: screen) == way)
}

/// A program that is the user's to type in is told by its command, or the title it has given itself, while the agent
/// waits for it. A turn that is over waits for nothing: a click on the field gives that the keys again, where there is
/// one to click.
@Test(
    arguments: [
        (Dialog.program, true, "make release", "\u{1B}[<0;2;8M\u{1B}[<0;2;8m"), (Dialog.program, false, nil, nil),
        (
            Dialog.program.replacing("$ make release    ", with: "Names").replacing("user", with: "user TUI"), true,
            "Names",
            "\u{1B}[<0;2;8M\u{1B}[<0;2;8m"
        ),
        (Dialog.lowProgram, true, "make release", "\t"), (Dialog.lowProgram, false, "make release", "\t"),
        (Dialog.program.replacing("user", with: "agent"), true, nil, nil)
    ] as [(String, Bool, String?, String?)])
func aProgramOfCrushsIsToldByItsTitle(_ screen: String, atWork: Bool, title: String?, wayOut: String?) throws {
    let menu = AgentMenu.crushs(untold: screen, atWork: atWork)
    #expect(menu?.question == title && menu?.wayOut == wayOut && menu?.isTerminals != false && menu?.isProgram != false)
    #expect(AgentMenu.hasProgram(on: screen))
    let ended = screen.replacing("● running", with: "exited 0 ")
    #expect(AgentMenu.crushs(untold: ended, atWork: atWork) == nil && !AgentMenu.hasProgram(on: ended))
}

/// What is sent as Crush works waits in a queue of its own, which it counts, and its last row says what an Esc does.
@Test(
    arguments: [
        (
            """
                ╭────────────╮
                │ ▶ 1 Queued │ ctrl+t open                                                          None
                ╰────────────╯
               > Brrrrr...
             :::                                                                                    ● crush-config
              ▼ NORMAL   esc clear queue • tab focus chat • shift+tab mode • / or ctrl+p commands •
            """, 1, false
        ),
        ("    │ ● To-Do 1/3 ││ ▶▶ 2 Queued │ ctrl+t close\n      Also the links", 2, false),
        ("  ▼ NORMAL   esc press again to cancel • tab focus terminal • shift+tab mode …", nil, true),
        ("  ▼ NORMAL   esc cancel • tab focus chat • shift+tab mode", nil, false)
    ] as [(String, Int?, Bool)])
func crushsQueueIsCounted(screen: String, count: Int?, asksAgain: Bool) {
    #expect(AgentMenu.crushsQueue(on: screen) == count && AgentMenu.crushAsksAgain(on: screen) == asksAgain)
}
