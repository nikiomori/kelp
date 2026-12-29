import AgentData
import Agents
import Core
import Foundation

extension Conversations {
    /// The file of a pi or an oh-my-pi here. Only when nothing says which is this session's is one looked for in its
    /// folder (`left`).
    static func piFile(of session: Session, runs: Bool, _ pick: Pick? = nil, root: URL?) -> URL? {
        let argv = session.argv
        func given(_ flags: [String]) -> String? {
            argv.lastIndex(where: flags.contains).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
        }
        if let file = given(["--session", "--resume"]), file.hasSuffix(".jsonl") { return URL(fileURLWithPath: file) }
        if session.agent == "omp", runs {   // it holds its file open, once it writes on after its first answer
            return openFile(pid: session.pid) { $0.contains(/\/[0-9T:.-]+Z_[0-9a-f-]{36}\.jsonl$/) }
                ?? noted(by: session.pid, root: root)
        }
        guard let root else { return nil }
        // Nil until its first prompt, which makes the file.
        if let id = given(["--session-id", "--session"]) { return PiHistory.file(id: id, root: root) }
        return left(by: session, PiHistory.files(cwd: session.cwd, root: root), pick) { _ in session.cwd }
    }

    /// The file oh-my-pi noted for its terminal, which `--continue` goes on with there. nil until its first answer
    /// makes the file, and for a note from before it started: its terminal's name was another's then.
    private static func noted(by pid: Int32, root: URL?) -> URL? {
        guard let root, let started = Subprocess.started(pid), let device = Subprocess.terminal(pid),
            let terminal = devname(dev_t(device), S_IFCHR).map({ String(cString: $0) })
        else { return nil }
        let files = FileManager.default
        let note = root.deletingLastPathComponent().appendingPathComponent("terminal-sessions/" + terminal).path
        guard let at = files.modified(note), at.timeIntervalSince1970 * 1e6 >= Double(started),
            let words = files.contents(atPath: note).map({ String(decoding: $0, as: UTF8.self) }),
            let file = words.split(separator: "\n").dropFirst().first.map(String.init), files.fileExists(atPath: file)
        else { return nil }
        return URL(fileURLWithPath: file)
    }

    /// pi launches with a pinned ID; OMP normally has no such flag, but holds its JSONL file open. Never use the
    /// newest file in the project: two agents in the same workspace can be replying at the same time.
    static func piTailScript(_ session: Session, localPID: Int32?, then: String? = nil) -> String? {
        guard let agent = session.agent, agent == "pi" || agent == "omp" else { return nil }
        let tail = #"tail -c \#(remoteTailBytes) < "$f""# + (then.map { " | " + $0 } ?? "")
        let read = #"if [ -f "$f" ] && [ ! -L "$f" ]; then \#(tail); exit; fi"#
        var parts: [String] = []
        if agent == "omp" {
            let pid =
                session.tmux.flatMap { Tmux.isOwn($0) ? panePID($0) : nil }
                ?? localPID.flatMap { $0 > 0 ? String($0) : nil }
            if let pid {
                let uuid = "[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}"
                parts += [
                    openAgentFile(pid: pid, executable: "^omp$", filename: "^/.*/[0-9T:.-]+Z_\(uuid)[.]jsonl$"), read
                ]
            }
        }
        let argv = session.argv.prefix { $0 != "--" }
        if let index = argv.lastIndex(where: { ["--session-id", "--session", "--resume"].contains($0) }),
            let value = argv.dropFirst(index + 1).first
        {
            if value.hasPrefix("/"), value.hasSuffix(".jsonl"), argv[index] != "--session-id" {
                // An explicit file, e.g. a Kelp hand-off, need not have the agent's usual filename.
                parts += ["f=" + ShellQuote.word(value), read]
            } else if let uuid = UUID(uuidString: value) {
                let root = #""${PI_CODING_AGENT_DIR:-$HOME/.\#(agent)/agent}/sessions""#
                parts += [
                    #"set -- \#(root)/*/*_\#(uuid.uuidString.lowercased()).jsonl"#, #"[ "$#" -eq 1 ] || exit 0"#,
                    "f=$1", read
                ]
            }
        }
        return parts.isEmpty ? nil : (parts + ["exit 0"]).joined(separator: "\n")
    }
}
