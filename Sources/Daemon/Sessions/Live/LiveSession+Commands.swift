import Agents
import Core
import Foundation

// The commands an agent runs, as its hooks tell of them: the one on its row, and those in the background.

extension LiveSession {
    static let commandLimit = 100

    /// Adds a command the shell tool started or ended (`kelp hook command`) to the session's list; the row says the one
    /// running. Returns the record when what it runs changed. `agent` is the subagent whose tool it is.
    func ran(_ command: AgentCommand, by agent: String? = nil) -> Session? {
        state.withLock { st in
            if let agent, !agent.isEmpty { st.commandAgents[command.id] = agent }
            if let index = st.commands.lastIndex(where: { $0.id == command.id }) {
                let started = st.commands[index].started   // the end keeps the start it was told of
                st.commands[index] = command
                st.commands[index].started = min(started, command.started)
            } else {
                st.commands.append(command)
                if st.commands.count > Self.commandLimit {
                    st.commands.removeFirst(st.commands.count - Self.commandLimit)
                    let kept = Set(st.commands.map(\.id))
                    st.commandAgents = st.commandAgents.filter { kept.contains($0.key) }
                }
            }
            _ = st.newCommands()
            if command.outcome == .background { st.kept.turnEnd.started(command.id, command: command.command) }
            let moved = command.outcome == .background && st.sentToBackground(command.command)
            let shown = st.showRunning()
            return moved || shown ? st.record : nil
        }
    }
}

extension LiveSession.State {
    /// One more change to its commands, for the watchers (`Watches.touched`).
    mutating func newCommands() -> Int {
        commandChanges += 1
        return commandChanges
    }

    /// Sets the row's running command: the last one started that hasn't ended (one moved to the background has ended).
    /// Returns whether that changed.
    mutating func showRunning() -> Bool {
        let now = commands.last { $0.outcome == nil }?.command
        guard now != record.running else { return false }
        record.running = now
        return true
    }

    /// Adds a command the agent sent to the background mid-turn to the record now, not only at the next Stop, so asking
    /// meanwhile still shows it runs. The agent isn't waiting for it yet; it works on, and only a Stop says it waits.
    /// Returns whether the record changed.
    mutating func sentToBackground(_ command: String) -> Bool {
        guard record.background?.contains(command) != true else { return false }
        record.background = (record.background ?? []) + [command]
        return true
    }

    /// Ends the open commands, because the turn or the program ended: a command whose end wasn't told (a denied
    /// permission, an interrupt) runs no more. The commands in the background outlive a turn, but not the program
    /// (`withBackground`), which takes its shells with it.
    mutating func endCommands(at now: Date, withBackground: Bool = false) {
        let open = commands.indices.filter {
            commands[$0].outcome == nil || (withBackground && commands[$0].outcome == .background)
        }
        for index in open {
            commands[index].outcome = .stopped
            commands[index].ended = now
        }
        if !open.isEmpty { _ = newCommands() }
        _ = showRunning()
    }
}
