import Testing

@testable import AgentData

// Claude Code 2.1.358's model screen (⌥P), as it draws it.

private let rule = String(repeating: "─", count: 60)
private let rows = """
    \(rule)
      Select model
      Your pick is the default for new sessions. For other models, use --model.
        1. Default (recommended)  Use the default model (currently Opus 5.6) · $4/$20 per Mtok
        2. Opus                   Opus 5.6 · For complex work and everyday tasks · $4/$20 per Mtok
        4. Sonnet                 Sonnet 5.6 · Most efficient for simpler tasks · $2/$10 per Mtok

    """

@Test(arguments: [
    (
        rows + "  ❯ 6. Sonnet 4.6 ✔           Newer version available\n  ◈ Max effort ←/→ to adjust\n", "Sonnet 4.6",
        "max"
    ),
    (
        rows + "  ❯ 5. Haiku                  Haiku 5.5 · Fast\n  ◐ Medium effort (default) ←/→ to adjust\n", "Haiku",
        "medium"
    ),
    // A small window shows a part of the list and nothing under it.
    ("\(rule)\n  Select model\n  ↑ 3 more\n  ❯ 4. Sonnet            Sonnet 5.6 · Most\n  ↓ 1 more\n", "Sonnet", nil),
    // Words of the chat's, with the prompt under them, and a permission in its place.
    (rows + "  ❯ 5. Haiku   Haiku 5.5\n\(rule)\n❯ go on\n\(rule)\n  ⏸ plan mode on\n", nil, nil),
    ("\(rule)\n Do you want to create a.txt?\n ❯ 1. Yes\n   2. No\n", nil, nil)
])
func theModelScreenIsRead(screen: String, row: String?, effort: String?) {
    let read = ClaudeScreens.models("❯ Look at the queue\n" + screen)
    #expect(read == row.map { .init(row: $0, effort: effort) })
}

@Test(arguments: [
    ("∷ Model set to sonnet (claude-sonnet-5-6) for this session only\n", ["claude-sonnet-5-6"]),
    ("∷ Model set to claude-sonnet-4-6 for this\n  session only\n", ["claude-sonnet-4-6"]),   // a narrow window
    (
        "∷ Model set to Default (claude-opus-5-6) for this session only\n"
            + "  Model set to haiku (claude-haiku-5-5) for this session only", ["claude-opus-5-6", "claude-haiku-5-5"]
    ), ("∷ Model set to fable (claude-fable-5-2) and saved as your default for new sessions\n", [])
])
func theModelItSaysItSetIsRead(screen: String, models: [String]) {
    #expect(ClaudeScreens.modelsSet(screen) == models)
}
