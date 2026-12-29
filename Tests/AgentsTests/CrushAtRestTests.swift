import Core
import Testing

@testable import Agents

// What Crush asks at rest in place of its field, as its terminal drew it.

private enum AtRest {
    /// A low and wide window has its sidebar beside the question. The plan's own frame is no dialog.
    static let plan = """
           ╭────────────────────────────────────────────────────────────────────────────╮
           │  1. Free the slot first.                                                   │   Skills ──────────────────
           │  2. Put the file back.                                                     │
           ╰────────────────────────────────────────────────────────────────────────────╯   ● crush-config
                                                                                           ● crush-hooks
            ?  Ready to start coding?                                                      ● jq

              Start coding       Code with YOLO       Revise plan


          ▼ PLAN   ←/→ switch • enter confirm • c start coding • y yolo coding …
        """
    static let narrow = """
           │  2. Put the file back.             │
           ╰────────────────────────────────────╯

            ?  Ready to start coding?

              Start coding
              Code with YOLO
              Revise plan


          ▼ PLAN  Plan with Crush before generatin…
        """
    static let change = """
            ?  What should change?

           > Describe the changes...



          ▼ PLAN   enter confirm • ctrl+j newline • esc back
        """
    static let checkpoint = """
           Session Summary

           Replaced 2 earlier messages • ~5 tokens

            ?  Keep this checkpoint?

              Keep       Discard       Redo with notes


         OKAY!  Previewed a checkpoint over 2 messages
        """
    static let notes = """
            ?  What should the next one do
          differently?

           > Describe what to change...



          ▼ NORMAL   enter confirm • ctrl+j newline • esc back
        """
}

private func click(_ column: Int, _ row: Int) -> String { "\u{1B}[<0;\(column);\(row)M\u{1B}[<0;\(column);\(row)m" }

/// Each answer is a click on its button, and the last button, which opens a field, is for words. Once that field is open
/// it is the same question still.
@Test(
    arguments: [
        (AtRest.plan, [7, 26], 8, 47), (AtRest.narrow, [7, 7], 6, 7), (AtRest.change, nil, 0, 0),
        (AtRest.checkpoint, [7, 18], 7, 32), (AtRest.notes, nil, 0, 0)
    ] as [(String, [Int]?, Int, Int)])
func whatCrushAsksAtRestIsRead(_ screen: String, answers: [Int]?, row: Int, words: Int) throws {
    let menu = try #require(AgentMenu.crushs(atRest: screen))
    let isPlan = [AtRest.plan, AtRest.narrow, AtRest.change].contains(screen), isNarrow = screen == AtRest.narrow
    #expect(menu.question == (isPlan ? PlanAsk.question : "Keep this checkpoint?"))
    #expect(menu.labels == (isPlan ? ["Start coding", "Code with YOLO"] : ["Keep", "Discard"]) && menu.words.isEmpty)
    #expect(menu.isTyping == (answers == nil) && menu.ownWords != nil && menu.ownLimit == (isPlan ? 1000 : 2000))
    if let answers {
        #expect(menu.options.map(\.key) == [click(answers[0], row), click(answers[1], row + (isNarrow ? 1 : 0))])
        #expect(menu.ownWords == click(words, row + (isNarrow ? 2 : 0)))
    }
    #expect(menu.option(for: "allow")?.label == (isPlan ? "Start coding" : nil) && menu.option(for: "deny") == nil)
    #expect(menu.isSame(as: try #require(AgentMenu.crushs(atRest: isPlan ? AtRest.change : AtRest.notes))))
}

/// A question that isn't known, or some of whose answers a low window hides, is told and left to the terminal. What the
/// agent wrote over its field is none.
@Test(arguments: [
    (AtRest.plan.replacing("Ready to start coding?", with: "Shall it be tested?   "), "Shall it be tested?"),
    (AtRest.narrow.replacing("      Revise plan\n", with: ""), PlanAsk.question),
    (AtRest.plan + "\n   > Ready...\n ::: \n ::: ", nil), ("   1. Yes\n   2. No\n\n ::: \n ::: ", nil)
])
func whatCrushAsksWithoutAnswers(_ screen: String, question: String?) {
    let menu = AgentMenu.crushs(atRest: screen)
    #expect(menu?.question == question && menu?.options.isEmpty != false && menu?.ownWords == nil)
}
