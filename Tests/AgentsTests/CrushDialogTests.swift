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
    /// What a narrow window shows over the chat after ⌃D, and a box that the agent wrote.
    static let none = """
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
}

/// It is told by its title, and left to the terminal, where Esc closes it.
@Test(arguments: [
    (Dialog.compact, "Compact (Preview First)"), (Dialog.commands, "Commands"), (Dialog.modes, "Mode"),
    (Dialog.quit, "Are you sure you want to quit?"), (Dialog.none, nil)
])
func aDialogOfCrushsIsToldByItsTitle(_ screen: String, title: String?) {
    let menu = AgentMenu.crushs(untold: screen)
    #expect(menu?.question == title && menu?.isTerminals != false && menu?.wayOut == title.map { _ in "\u{1B}" })
}
