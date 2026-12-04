import Core
import Foundation

/// Run Again (`SessionRestart.runAgain`): what a terminal ran when Kelp went down, run in its new shell.
extension SessionRestart {
    /// The lines Run Again types into `old`'s new shell (`typed`). Refused for what it doesn't run.
    static func typedAgain(_ old: Session, root: URL) throws -> [String] {
        guard let again = old.runAgain else {
            throw RPCError.invalidParams(
                "Nothing to run again: only a command a terminal ran when Kelp went down, and never one with sudo.")
        }
        return try typed(again, in: old, root: root)
    }

    /// What is typed into the new shell once it's ready, as if by hand. For a line: `cd` to the folder it ran in when
    /// that isn't the terminal's own, then the line. For a program's own way back: a fixed line that reads the folder
    /// and the arguments from a file only the user can read, one to a line, removes it, and runs them, so no argument
    /// is ever read as shell text.
    static func typed(_ again: RunAgain, in old: Session, root: URL) throws -> [String] {
        switch again {
        case .line(let line):
            guard let dir = old.shellCommand?.dir, Paths.real(dir) != Paths.real(old.cwd) else { return [line] }
            guard Paths.real(dir) != nil else { throw gone(dir) }
            return ["cd -- " + ShellQuote.word(dir), line]
        case .argv(let command):
            // The folder the program said matters to it; one it only worked in doesn't, as a new shell's wouldn't.
            let dir = command.cwd.flatMap { Paths.real($0) == nil ? nil : $0 }
            if command.cwdSaid == true, let said = command.cwd, dir == nil { throw gone(said) }
            let folder = root.appendingPathComponent("run-again")
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = folder.appendingPathComponent(UUID().uuidString)
            let text = ([dir ?? ""] + command.argv).map { $0 + "\n" }.joined()
            guard FileManager.default.createFile(
                atPath: file.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
            else { throw RPCError.internalError("Couldn't write \(file.path).") }
            return [runner + " " + ShellQuote.word(file.path)]
        }
    }

    /// Runs the folder (first line, maybe empty) and arguments (one a line) in the file named after it. `exec` runs a
    /// program found on PATH, never a function or a builtin of the same name.
    static let runner =
        "sh -c '"
        + [
            "f=$1", "{ IFS= read -r d", "set --", "while IFS= read -r a", "do set -- \"$@\" \"$a\"", "done",
            "} < \"$f\"", "rm -f -- \"$f\"", "[ -z \"$d\" ] || cd -- \"$d\" || exit", "exec \"$@\""
        ].joined(separator: "; ") + "' kelp"

    private static func gone(_ dir: String) -> RPCError {
        RPCError.invalidParams("Not run again: the folder it ran in, \(dir), is gone.")
    }
}
