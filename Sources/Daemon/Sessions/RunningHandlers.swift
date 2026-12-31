import Agents
import Core
import Foundation

extension SessionRunningStop: Handled {
    static let agents = AgentAccess.none
    func handle(_ processes: SessionProcesses) throws -> Done {
        // Looked at anew: its number may be another process's by now.
        guard processes.live[id]?.running().contains(where: { $0.pid == pid }) == true else {
            throw RPCError.invalidParams("That command has ended.")
        }
        Subprocess.stopTree(pid)
        return Done()
    }
}

extension LiveSession {
    static func runningTopic(_ key: String, _ sessions: Sessions, _ offloads: Slots) -> Watches.Topic {
        Watches.Topic { _ in
            do {
                let now = try await offloads.run { sessions.existing(key)?.running() ?? [] }
                return (Watches.line(RunningEvent(session: key, commands: now)), 3)
            } catch { return (nil, 3) }   // only a daemon that stops: nothing here fails
        }
    }

    /// The commands in the background that still run, each by the shell its agent gave it.
    func running() -> [RunningEvent.Command] {
        let snapshot = snapshot, commands = snapshot.background ?? []
        guard !commands.isEmpty else { return [] }
        var taken = Set<pid_t>()
        return pty.tree().dropFirst().compactMap { pid in   // the first is the agent
            guard !taken.contains(pid), let args = Subprocess.arguments(pid), let program = args.first,
                Tmux.shells.contains((program as NSString).lastPathComponent),
                // The longest: "npm run dev" is in the line of "npm run dev:api" too.
                let command = commands.filter({ Self.runs($0, args) }).max(by: { $0.count < $1.count }),
                let start = Subprocess.started(pid)
            else { return nil }
            let all = Subprocess.tree(pid)
            taken.formUnion(all)
            let ports = all.flatMap { one in
                SessionProcesses.listening(one).map {
                    PortsList.Port(port: $0, pid: one, command: PTY.name(of: one) ?? "", session: snapshot.id)
                }
            }
            return .init(
                pid: pid, command: command, since: Date(timeIntervalSince1970: Double(start) / 1_000_000),
                ports: ports, printed: PTY.printsTo(pid).flatMap(Self.lastLines))
        }
        .sorted { $0.since < $1.since }
    }

    /// The last lines of what a command printed, without colours. Of a line it wrote over, the last.
    static func lastLines(of path: String) -> String? {
        guard let data = Data(tail: 8192, of: URL(fileURLWithPath: path)) else { return nil }
        let lines = StatusDetector.stripANSI(String(decoding: data, as: UTF8.self))
            .split(whereSeparator: { $0 == "\n" || $0 == "\r\n" })
            .map { $0.split(separator: "\r").last.map(String.init) ?? "" }
            .filter { !$0.allSatisfy(\.isWhitespace) }
        return lines.isEmpty ? nil : lines.suffix(5).joined(separator: "\n")
    }
}

extension PTY {
    /// The file a process prints to, or nil when that is no file.
    static func printsTo(_ pid: pid_t) -> String? {
        var info = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, STDOUT_FILENO, PROC_PIDFDVNODEPATHINFO, &info, size) == size,
            info.pvip.vip_vi.vi_stat.vst_mode & S_IFMT == S_IFREG
        else { return nil }
        let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }
}
