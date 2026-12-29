import Agents
import Core
import Testing

/// Grok's question about its plan, as its terminal drew it. `rest` is what stands under its field.
private func groksPlan(_ keys: String, field: String = "plan approval", _ rest: String) -> String {
    """

      ╭─ plan.md ─────────────────────────────────────────────────────────── [↗] ─╮
      │1 Upload queue                                                             │
      │2                                                                          │
      │3 1. Put the file back before the slot is freed                            │
      │                                                                           │
      │───────────────────────────────────────────────────────────────────────────│
      │ \(keys) │
      ╰───────────────────────────────────────────────────────────────────────────╯
        ◆ Waiting for plan approval

      ╭───────────────────────────────────────────────────────────────────────────╮
      │ ❯ Build anything                                                          │
      ╰─────────────────────────────────── Grok 4.7 · \(field) · auto-review ─╯

      \(rest)
    """
}
/// Wide, and as narrow as a chat beside another gets.
private let wide =
    "a approve  |  s request changes  |  m build in auto-review  |  c comment  |  y copy plan  |  q quit plan"
private let narrow = "        a approve  |  s request changes          "
private let commented =
    "a approve w/ comments  |  s request changes  |  m build in auto-review  |  c comment 1 ●  |  q quit plan"
private let onPlan = "c:comment  │  y:copy plan  │  a:approve  │  q:quit plan  │  v:select  │  Tab:prompt"

/// Both answers are offered however narrow the window is and with comments to its lines, and the user's own words have
/// a key.
@Test(arguments: [
    (wide, onPlan), (narrow, "c:comment  │  y:copy plan  │  a:approve"), (commented, "s:send  │  Tab:prompt")
])
func groksPlanIsAskedWithItsAnswers(keys: String, rest: String) throws {
    let screen = groksPlan(keys, rest), waiting = "◆ Waiting for plan approval"
    let menu = try #require(AgentMenu.read(screen))
    #expect(AgentMenu.read(screen.replacing(waiting, with: "")) == menu)   // in a chat that is gone on with
    #expect(AgentMenu.read(screen.replacing(" · auto-review", with: "")) == menu)   // one that asks before each step
    #expect(menu.question == PlanAsk.question && menu.labels == ["Approve", "Quit plan"])
    #expect(menu.options.map(\.key) == ["a", "q"] && menu.ownWords == "\t" && !menu.isTyping && !menu.isAway)
    #expect(menu.option(for: "allow")?.label == "Approve" && menu.option(for: "deny")?.label == "Quit plan")
}

/// After Tab or `s` the field has the keys: it takes words, and an answer needs the plan again.
@Test(arguments: ["Tab:plan  │  Esc:back", "Enter:request changes  │  Tab:plan  │  Esc:back"])
func groksPlanTakesWordsInTheField(rest: String) throws {
    let menu = try #require(AgentMenu.read(groksPlan(wide, rest)))
    #expect(menu.isTyping && menu.isAway && menu.labels == ["Approve", "Quit plan"])
}

/// A letter would go into the comment that is written, and other letters may answer something else. A plan that was
/// answered asks nothing, nor does one that only stands in what an agent printed.
@Test func groksPlanIsntAskedWithoutItsField() {
    #expect(AgentMenu.read(groksPlan(wide, field: "commenting L1", "Enter:save comment  │  Esc:cancel")) == nil)
    #expect(AgentMenu.read(groksPlan("y approve  |  s request changes", onPlan)) == nil)
    let over =
        groksPlan(wide, onPlan)
        + "\n  ◆ Plan mode exited\n  ╭───╮\n  │ ❯ │\n  ╰─ Grok 4.7 · auto-review ─╯\n  Ctrl+.:shortcuts"
    #expect(AgentMenu.read(over) == nil)
    let printed = AgentMenu.read(
        groksPlan(wide, onPlan) + "\n\nWhich file goes first?\n\n› 1. The failed one\n  2. The next one")
    #expect(printed?.labels == ["The failed one", "The next one"])
}
