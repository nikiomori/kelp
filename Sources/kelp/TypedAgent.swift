import Core
import Foundation

/// `kelp __agent claude …`, which Kelp's shell integration runs when you type `claude …` in a terminal: asks the daemon
/// to take the terminal for that agent's chat, then becomes the agent, in this same process. Without a daemon (or with
/// one too old or too busy), and when a pipe is on either end, the agent runs as typed.
func typedAgent() async -> Never {
    let typed = Array(CommandLine.arguments.dropFirst(2)), env = ProcessInfo.processInfo.environment
    var argv = typed
    if let id = env["KELP_SESSION"], isatty(0) == 1, isatty(1) == 1 {
        do {
            let client = try RPCClient(socket: env["KELP_SOCKET"] ?? Paths.socket.path)
            let ask = SessionTyped(id: id, command: typed[0], args: Array(typed.dropFirst()))
            if let start = try await client.call(ask) {
                argv = [typed[0]] + start.args
                for (key, value) in start.env { setenv(key, value, 1) }
            }
        } catch { argv = typed }
    }
    become(argv)
}
