// What an agent asks before it does what a command of the user's says ("/goal drop": "Drop goal? Yes / No").

extension AgentMenu {
    /// Whether one of its answers is a No, or ends something ("Exit and stop tasks").
    public var hasNo: Bool { options.contains { Self.isNo($0.label) } }

    /// What `agent` asks on `screen` after `command`. A list to choose from (/model) has neither a question of its own
    /// nor a "No". One with its answers side by side (Kilo's "Cancel  Confirm", which lies over the conversation) is
    /// told by the command: only its terminal answers that.
    public static func asked(
        after command: String, on screen: String, of agent: String?, columns: Int? = nil
    ) -> AgentMenu? {
        if screen.contains(/(?m)\ {2}Cancel\ {2}Confirm(\ {2}|$)/) { return .terminals(command) }
        guard var found = found(on: screen, of: agent, columns: columns), found.others != nil || found.menu.hasNo
        else { return nil }
        found.menu.words.removeFirst(found.others ?? 0)
        found.menu.isNoCommand = true   // the one that runs in the turn beneath has nothing to do with it
        return found.menu
    }

    /// What is in a box that lies over the conversation, whose words go on at both its sides: Codex's (/archive), which
    /// ends with its keys, or one with a frame, as Qwen Code's (/init). nil without one: what an agent asks in place of
    /// its field has nothing beside it. `columns`: how wide the window is, then how wide the box in it.
    static func box(on screen: String, _ columns: Int? = nil) -> (screen: String, columns: Int)? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
        let hint = "  enter select · esc back"
        if let last = rows.lastIndex(where: { $0.contains(hint) }), let end = rows[last].range(of: hint),
            case let edge = Cells.count(rows[last][..<end.lowerBound]), edge > 0
        {
            // In a narrow window it leaves two columns at each side.
            let own = rows[...last].map { Cells.cut($0, edge..<edge + 72).replacing(/\ {3,}\S{1,2}$/, with: "") }
            let wide = columns ?? rows.map { Cells.count($0) }.max() ?? 0
            return (own.joined(separator: "\n"), min(72, wide - 2 * edge))
        }
        guard let last = rows.lastIndex(where: { $0.contains(/╰─+╯/) }), let end = rows[last].firstRange(of: /╰─+╯/),
            case let edge = Cells.count(rows[last][..<end.lowerBound]), case let width = rows[last][end].count,
            let first = rows[..<last].lastIndex(where: { Cells.cut($0, edge..<edge + width).contains(/^╭─.*╮$/) }),
            rows[first...last].contains(where: { !Cells.cut($0, 0..<edge).allSatisfy(\.isWhitespace) })
        else { return nil }
        return (rows[first...last].map { Cells.cut($0, edge..<edge + width) }.joined(separator: "\n"), width)
    }
}
