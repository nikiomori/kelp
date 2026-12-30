import Agents
import Core
import Foundation

extension LiveSession {
    /// The background commands among a Stop hook's `background_tasks` that listen on a TCP port now, they or what they
    /// started (`TurnEnd.isServer`).
    func serving(_ tasks: [JSONValue]) -> Set<String> {
        let commands = tasks.filter { $0["type"]?.string == "shell" }.compactMap { $0["command"]?.string }
        guard !commands.isEmpty else { return [] }
        let tree = pty.tree()
        return Set(commands.filter { Self.listens($0, among: tree) })
    }

    /// Whether the command the agent waits for (`Session.awaiting`) has come to listen on a port since its Stop: a
    /// server that was slow to open it.
    func awaitedServes() -> Bool {
        guard let command = snapshot.awaiting else { return false }
        return TurnEnd.isServer(command, listening: Self.listens(command, among: pty.tree()))
    }

    /// Whether a process under the session's program that runs `command` listens, it or a process it started. Claude
    /// Code runs a background command as `zsh -c "… eval '<command>' …"`, a quote in it written as `'"'"'` (2.1.358) or
    /// as `'\''` (before).
    static func listens(_ command: String, among tree: [pid_t]) -> Bool {
        let said = ["'", #"'"'"'"#, #"'\''"#].map { command.replacingOccurrences(of: "'", with: $0) }
        let shells = tree.filter { pid in
            let line = Subprocess.arguments(pid)?.dropFirst().joined(separator: " ") ?? ""
            return said.contains { line.contains($0) }
        }
        return shells.contains { Subprocess.tree($0).contains { !SessionProcesses.listening($0).isEmpty } }
    }
}
