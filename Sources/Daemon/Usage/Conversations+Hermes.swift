import AgentData
import Agents
import Core
import Foundation

extension Conversations {
    /// Hermes' chat. One that `runs` notes it for its terminal as it starts and at each change, for its `--continue`. A
    /// profile of Hermes' (`-p`, `hermes profile use`) is a home of its own, which the log that it holds open tells.
    static func hermesChat(
        of session: Session, runs: Bool, _ pick: Pick?, root: URL? = AgentHome.dir("hermes")
    ) -> URL? {
        guard let root else { return nil }
        var homes = [root] + FileManager.default.items(in: root.appendingPathComponent("profiles"))
        if runs {
            let log = openFiles(pid: session.pid) { $0.hasSuffix("/logs/agent.log") }.first
            if let home = log?.deletingLastPathComponent().deletingLastPathComponent() { homes = [home] }
            if let note = note(by: session.pid, in: homes[0], { "tty-dev-" + $0 }) {
                return HermesChat.url(noted: note, in: homes[0].appendingPathComponent(HermesChat.file))
            }
        }
        let databases = homes.map { $0.appendingPathComponent(HermesChat.file) }
        if let named = named(session) {
            return databases.first { HermesChat.has(named, in: $0) }.flatMap { HermesChat.url(named, in: $0) }
        }
        return databases.lazy.compactMap { database in
            switch pick {
            case .first(let since, let others)?:
                HermesChat.first(cwd: session.cwd, since: since, but: others, in: database)
            case .latest(let others)?: HermesChat.newest(cwd: session.cwd, but: others, in: database)
            case nil: nil
            }
        }.first
    }

    /// What the agent `pid` noted for its terminal in its `home`, in the file `name` calls that. nil for a note from
    /// before it started: the terminal's name was another's then.
    static func note(by pid: Int32, in home: URL, _ name: (String) -> String = { $0 }) -> String? {
        guard let started = Subprocess.started(pid), let device = Subprocess.terminal(pid),
            let terminal = devname(dev_t(device), S_IFCHR).map({ String(cString: $0) })
        else { return nil }
        let files = FileManager.default, note = home.appendingPathComponent("terminal-sessions/" + name(terminal)).path
        guard let at = files.modified(note), at.timeIntervalSince1970 * 1e6 >= Double(started) else { return nil }
        return files.contents(atPath: note).map { String(decoding: $0, as: UTF8.self) }
    }
}
