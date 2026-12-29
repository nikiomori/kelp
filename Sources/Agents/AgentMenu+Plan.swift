import Core

// Grok's plan, a box over its field. A line under the plan says the letters that answer it.

extension AgentMenu {
    /// What Grok reports of every plan. The question says more.
    public static let groksPlanReport = "Review the plan"

    static func plan(_ screen: String) -> AgentMenu? {
        let rows = screen.split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) }
        // Its field and what the keys do are the last on the screen. While a comment is written to one of the plan's
        // lines, the field's frame says so in place of this, and a letter would go into it.
        guard let keys = rows.last, rows.dropLast().last?.contains("· plan approval ·") == true,
            // The letters are the last row of the plan's box, the one over the field's.
            let field = rows.lastIndex(where: { $0.contains("╭") }),
            let end = rows[..<field].lastIndex(where: { $0.contains("╰") }), end > 0,
            rows[end - 1].contains(/│ *a approve( w\/ comments)? +\| +s request changes\b/)
        else { return nil }
        var menu = AgentMenu(options: [Option(label: "Approve", key: "a"), Option(label: "Quit plan", key: "q")])
        menu.question = PlanAsk.question
        // Tab goes to the field, which takes the words then, and back. `s` would send the comments there are at once.
        menu.ownWords = "\t"
        menu.isAway = keys.contains("Tab:plan")
        menu.isTyping = menu.isAway
        return menu
    }
}
