import Foundation

/// The command a terminal's shell runs now or ran last, as Kelp's shell integration marks it (OSC 133 C, then D with
/// its exit code). A command that runs `long` seconds shows on its tab: working while it runs, then done or failed.
public struct ShellCommand: Codable, Sendable, Equatable {
    /// The command line as typed.
    public var line: String
    public var started: Date
    /// Set once the command has run `ShellCommand.long` seconds. Shorter ones mark nothing, so nothing blinks.
    public var long: Bool?
    /// When it ended, and its exit code (nil when the shell didn't say). Both nil while it runs.
    public var ended: Date?
    public var exit: Int?
    /// The folder the shell was in as the command started, read from the system.
    public var dir: String?
    /// When Kelp's going down (the Mac or Kelp restarting) ended the terminal while the command ran: Run Again offers
    /// it (`Session.runAgain`).
    public var cut: Date?

    public init(
        line: String, started: Date, long: Bool? = nil, ended: Date? = nil, exit: Int? = nil, dir: String? = nil,
        cut: Date? = nil
    ) {
        self.line = line
        self.started = started
        self.long = long
        self.ended = ended
        self.exit = exit
        self.dir = dir
        self.cut = cut
    }

    /// How long a command runs before its tab shows it.
    public static let long: TimeInterval = 10

    /// What the command's tab shows: working while a long one runs, done or failed once it ended, nothing for a short
    /// one or one you stopped.
    public var mark: AgentStatus? {
        guard long == true, !stopped else { return nil }
        guard ended != nil else { return .working }
        return (exit ?? 0) == 0 ? .done : .error
    }

    /// Stopped by you rather than failed: ⌃C (SIGINT), or a job stopped (STOP, TSTP, TTIN, TTOU), as the shell reports
    /// them here (128 plus macOS's signal number).
    public var stopped: Bool { exit.map { [130, 145, 146, 149, 150].contains($0) } ?? false }
}
