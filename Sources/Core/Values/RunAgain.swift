import Foundation

/// A program's own way back (OSC 7577, `ProgramResume`), as the terminal holds it: the arguments, each one as it is,
/// the folder, the program that said it and when Kelp took it.
public struct ResumeCommand: Codable, Sendable, Equatable {
    public var argv: [String]
    /// The folder the program said, or else the one it worked in when it said it.
    public var cwd: String?
    /// Whether `cwd` is the program's own: then it matters, and a folder gone means it doesn't run.
    public var cwdSaid: Bool?
    public var pid: Int
    public var at: Date
    public init(argv: [String], cwd: String? = nil, cwdSaid: Bool? = nil, pid: Int, at: Date) {
        self.argv = argv
        self.cwd = cwd
        self.cwdSaid = cwdSaid
        self.pid = pid
        self.at = at
    }
}

/// What Run Again runs in a terminal that Kelp's going down ended while a program ran in front: the command the
/// program said brings it back, or else the line typed.
public enum RunAgain: Equatable, Sendable {
    case argv(ResumeCommand)
    case line(String)

    /// Programs that run what follows as someone else: never run again without someone there to type a password.
    static let elevating: Set = ["sudo", "doas", "su", "pkexec", "run0"]

    /// How the bar names it: the line, or the arguments with spaces between them (one that is empty or has a space or a
    /// quote in quotes). Characters that change how text reads (a right-to-left override) show as their codes, so what
    /// shows is what runs.
    public var shown: String {
        switch self {
        case .line(let line): Self.plain(line)
        case .argv(let command):
            command.argv.map { word in
                let shown = Self.plain(word)
                return word.isEmpty || word.contains(where: " \"'".contains) ? "'\(shown)'" : shown
            }.joined(separator: " ")
        }
    }

    private static func plain(_ text: String) -> String {
        text.unicodeScalars.map {
            $0.properties.generalCategory == .format || $0.value < 0x20 || (0x7F...0x9F).contains($0.value)
                ? String(format: "\\u{%X}", $0.value) : String($0)
        }.joined()
    }

    /// The file name of a line's program, past `NAME=value` words: "sudo" for `FOO=1 /usr/bin/sudo x`.
    static func program(_ line: String) -> String? {
        line.split(whereSeparator: \.isWhitespace).first { !$0.contains("=") }.map(name)
    }

    /// A program's name, without the folders before it.
    fileprivate static func name(_ path: Substring) -> String {
        path.split(separator: "/").last.map(String.init) ?? String(path)
    }
}

extension Session {
    /// What Run Again runs here, or nil: only in an ended terminal whose command was running in front when Kelp went
    /// down (`ShellCommand.cut`), never one that runs as someone else (sudo). A program's own way back wins over the
    /// line typed, when the program said it while that line ran.
    public var runAgain: RunAgain? {
        guard isTerminal, status == .exited, let command = shellCommand, command.cut != nil else { return nil }
        if let resume, resume.at >= command.started, let first = resume.argv.first {
            return RunAgain.elevating.contains(RunAgain.name(Substring(first))) ? nil : .argv(resume)
        }
        guard let program = RunAgain.program(command.line), !RunAgain.elevating.contains(program) else { return nil }
        return .line(command.line)
    }
}
