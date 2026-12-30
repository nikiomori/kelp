import Agents
import Core
import Foundation

// What an agent asks before it does what a command of the user's says ("/goal drop": "Drop goal? Yes / No"). No agent
// tells of it. The row asks it with its answers, also while the turn beneath goes on, and what is sent waits until it
// is answered: typed there, its Return would say Yes.

/// A command that was sent. It may have opened a dialog of the agent's own, or made it ask.
struct SentCommand {
    let name: String, at: Date
    /// Whether it was typed in the terminal, where the user sees what comes of it.
    let isTyped: Bool
    /// Whether the agent asks something for it, until that is gone from its screen.
    var asks = false

    /// nil for a message.
    init?(_ line: String, at: Date, isTyped: Bool) {
        guard let command = ClaudeCommands.parse(line), !line.contains("\n") else { return nil }
        self.init(name: line.count > 40 ? "/" + command.name : line, at: at, isTyped: isTyped)
    }
    init(name: String, at: Date, isTyped: Bool, asks: Bool = false) {
        (self.name, self.at, self.isTyped, self.asks) = (name, at, isTyped, asks)
    }
}

extension LiveSession.State {
    /// The command to look for a question of on the screen: for a while after it came from Kelp, and as long as its
    /// question is there. Crush's are looked for by its own signs (`crushMayAsk`).
    var askingCommand: SentCommand? {
        guard let command = dialog.command, record.agent != "crush" else { return nil }
        let isNew = command.at > record.turnAt ?? .distantPast && Date().timeIntervalSince(command.at) < 10
        return command.asks || !command.isTyped && isNew ? command : nil
    }
    /// Looks for what Codex asks about the goal of a chat opened again, in the last `count` bytes it printed before its
    /// first prompt. It is asked, and waited for, as if /goal had made it ask.
    mutating func noteGoalAsked(in count: Int) {
        guard !typedYet, readsDialogs, dialog.command == nil,
            StartupQuestion.asksOfGoal(ring.suffix(count + 200), agent: agent.id)
        else { return }
        dialog.command = SentCommand(name: "/goal", at: Date(), isTyped: false)
    }
    /// Whether the row asks it.
    var asksBack: Bool { dialog.before != nil && dialog.command?.asks == true }
    /// Whether what the row asks came of what the user did: that, or a dialog that they opened (`fieldTakes`).
    var isUsers: Bool { asksBack || dialog.own != nil }
    /// Whether what is sent only waits for what the row asks, and answers nothing: that, or a dialog of the user's own
    /// over an agent at work.
    var asksForCommand: Bool { asksBack || dialog.own != nil && dialog.before == .working }

    /// Whether `state`, which the agent reports of its turn, changes nothing yet: what only its screen shows stands
    /// until that ends it. Crush reports one as its terminal gets the focus too, and its programs end with the turn.
    mutating func restsBehindDialog(_ state: String) -> Bool {
        guard let before = dialog.before, isUsers || record.agent == "crush", dialog.menu?.isProgram != true,
            ["idle", "done", "error"].contains(state) || isUsers && state == "working"
        else { return false }
        if state == "working" {
            dialog.before = .working
        } else if before == .working {
            dialog.before = state == "error" ? .error : refusesNow ? .idle : .done
        }
        return true
    }
}

extension LiveSession {
    /// Whether what is over the field asks something. It is told with its answers from the next look on.
    func asksBack(_ left: LeftOpen) -> Bool {
        guard let size = pty.size else { return false }
        let (drawn, before) = state.withLock { state in
            let before = state.dialog.command
            state.dialog.command = before ?? SentCommand(name: left.name, at: left.since, isTyped: true)
            state.dialog.command?.asks = true
            return (state.drawn, before)
        }
        let asks = menu(drawn, size, nil) != nil
        state.withLock { state in
            guard asks else { return state.dialog.command = before }
            state.dialog.read = -1
            state.trail.add("it asks something before it does \(left.name): what is sent waits")
        }
        return asks
    }

    /// What the user has open over the field, as it is there now: once it is gone its Esc would reach the turn. nil
    /// when the row asks nothing like that.
    func usersDialog() -> AgentMenu?? {
        guard state.withLock(\.isUsers), let size = pty.size else { return nil }
        return .some(menu(state.withLock(\.drawn), size, nil))
    }
}
