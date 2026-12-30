import Core
import Foundation

// What a narrow window does to a dialog: an answer goes on in the next row, or is cut, and so is what is asked. The
// rest of that is where it isn't cut.

extension AgentMenu {
    /// What is told of it when the whole of what it asks about isn't known: that there is more, as a hook's words say
    /// (`Hooks.shownWhole`), and no answers.
    public var cutShort: AgentMenu {
        let asks = command.map { command in
            let input = JSONValue.object(["command": .string(command + "\n…")])
            return Hooks.permissionAsk(.object(["tool_name": "Bash", "tool_input": input]))
        }
        let short = question.map { $0.trimmingCharacters(in: ["?", "…", " "]) + " …?" }
        return AgentMenu(options: [], question: asks ?? short, isCut: true)
    }
}
