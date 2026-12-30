import Agents

// Which command a dialog on an agent's screen is about, of those that the agent's file says are open.

extension LiveSession {
    /// The command `menu` asks about: the one it shows, of the calls that nothing came of yet, or the only one of them.
    /// The words as they are shown when all of them are and the file has none. nil when some are missing, and for one
    /// that only its terminal answers: that is about no command.
    static func whole(_ menu: AgentMenu, _ open: [String?]) -> String? {
        guard !menu.isTerminals, !menu.isNoCommand else { return nil }
        func flat(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        let commands = open.compactMap(\.self)
        guard let shown = menu.command.map(flat) else {
            // Beside a command it may ask about a file.
            let said = flat(menu.words.joined())
            return commands.last { said.contains(flat($0)) } ?? (open.count == 1 ? open[0] : nil)
        }
        // Beside "make test" one of the agent's own may ask for "make test-all".
        return commands.last { flat($0) == shown }
            ?? (menu.isCut ? commands.last { flat($0).hasPrefix(shown) } : menu.command)
    }
}
