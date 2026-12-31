import Testing

@testable import Core

/// What a line shows of an agent's words: the marks go, and what only looks like one stays, as all of code does.
@Test(arguments: [
    ("A slot is taken in `dequeue(_:)`, and **given back**", "A slot is taken in dequeue(_:), and given back"),
    ("## Result", "Result"), ("- first `y`", "first y"), ("> quoted", "quoted"), ("1. one", "1. one"),
    ("**`Queue.swift`**: *two* lines", "Queue.swift: two lines"), ("**«Готово»**, (*really*)", "«Готово», (really)"),
    ("See [the plan](docs/plan.md) and ![a chart](<out/my chart.png>)", "See the plan and a chart"),
    ("Checked `**/*.swift` and *all* of it", "Checked **/*.swift and all of it"),
    ("A **bold `*args*` one**", "A bold *args* one"), ("Cut in the middle of `dequeu…", "Cut in the middle of dequeu…"),
    ("5 * 3 * 2, a*b*c, -5 and __init__.py", "5 * 3 * 2, a*b*c, -5 and __init__.py"),
    ("Moved src/**/*.ts for #12, C# and [ ] too", "Moved src/**/*.ts for #12, C# and [ ] too"),
    ("Allow git *:* or npm run *", "Allow git *:* or npm run *"), ("", "")
])
func aLineHasTheWordsWithoutTheirMarkdown(written: String, shown: String) {
    #expect(written.withoutMarkdown == shown)
}
