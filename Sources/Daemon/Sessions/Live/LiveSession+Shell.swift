import Agents
import Core
import Foundation

/// What a terminal's shell tells through Kelp's integration (`ShellIntegration`): its marks, and programs' ways back.
extension LiveSession {
    /// The folder the shell was in at its last prompt (Kelp's marks); nil for a shell without them, or another program.
    var shellFolder: String? { state.withLock { $0.shellFolder } }

    /// Takes the terminal's tag and token from the environment its shell started with.
    func useShellKeys(_ env: [String: String]) {
        state.withLock {
            $0.marksTag = env[ShellMarks.tagVariable]
            $0.resumeToken = env[ProgramResume.tokenVariable]
        }
    }

    /// The same, for a shell taken over from the kelpd before this one: from the environment it started with.
    func readShellKeys() {
        useShellKeys(Subprocess.environment(pty.pid, keys: [ShellMarks.tagVariable, ProgramResume.tokenVariable]))
    }

    /// Types what Run Again runs (`SessionRestart.typed`) once the shell is ready. A program's own way back is typed
    /// as `kelp-resume`'s line; the command it starts is recorded as the program (`readMarks`).
    func runAgain(_ lines: [String], _ again: RunAgain) {
        if case .argv(let command) = again, let line = lines.last { state.withLock { $0.againTyped = (line, command) } }
        lines.forEach { queuePrompt($0) }
    }

    /// Reads the shell's marks and the programs' ways back in a chunk (`readMarks`, `readResume`). Returns whether the
    /// record changed.
    func readShell(_ text: String, _ chunk: Data, _ st: inout State) -> Bool {
        let shell = pty.pid
        let marked = st.readMarks(text, chunk)
        let resumed = st.readResume(text, chunk, owns: { Self.runs($0, in: shell) }, folder: Self.folder)
        return marked || resumed
    }

    /// Whether `pid` is a program the shell runs itself, as the user: not one under another program (`sudo`, a
    /// multiplexer), nor one run as someone else.
    static func runs(_ pid: pid_t, in shell: pid_t) -> Bool {
        Subprocess.parent(pid) == shell && Subprocess.owner(pid) == getuid()
    }

    /// The folder a process of the user's works in now, or nil.
    static func folder(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }
}
