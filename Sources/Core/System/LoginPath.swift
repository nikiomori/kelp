import Foundation
import os

/// The PATH agents need, and what else the user's shell profile exports. A daemon started from Finder only has
/// /usr/bin:/bin and launchd's few variables, while agent CLIs live where the profile points (~/.local/bin, Homebrew,
/// npm…) and read what it exports (an API key, a proxy, JAVA_HOME). Both are read once from a login shell, plus
/// well-known dirs for the PATH. Only the daemon reads them, starting at launch in the background, and the app asks the
/// daemon (`process.which`).
public enum LoginPath {
    /// When KELP_LOGIN_PATH is set (in tests, where the user's profile must not run), it is the PATH and no shell runs.
    static let shared = Once { ProcessInfo.processInfo.environment["KELP_LOGIN_PATH"] ?? readShell() }
    /// What the last read found the login shell exports (`exports`).
    static let exported = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    /// The PATH. The first read waits for the login shell, which can take seconds with a slow profile.
    public static var value: String { shared.value }

    /// What the login shell exports that the daemon's own environment lacks or has otherwise (`exports`). The first
    /// read waits for the login shell, as `value` does.
    public static var environment: [String: String] {
        _ = shared.value
        return exported.withLock { $0 }
    }

    /// Reads the login shell: keeps what it exports and returns the PATH. nil where no program may start here.
    private static func readShell() -> String? {
        guard let shell = shellEnvironment() else { return nil }
        exported.withLock { $0 = exports(shell, daemon: ProcessInfo.processInfo.environment) }
        return path(shell["PATH"] ?? "")
    }

    /// Asks the login shell for the PATH again, after an installer has just added its folder to the profile (opencode,
    /// Grok and Kimi do), because the PATH read at launch doesn't have that folder. A read that fails or comes back
    /// empty keeps the old PATH.
    public static func reread() {
        guard ProcessInfo.processInfo.environment["KELP_LOGIN_PATH"] == nil else { return }   // Set: nothing to read.
        guard let shell = shellEnvironment(), shell["PATH"]?.isEmpty == false else { return }
        exported.withLock { $0 = exports(shell, daemon: ProcessInfo.processInfo.environment) }
        reread(shared, from: shell["PATH"])
    }

    static func reread(_ once: Once, from shell: String?) {
        guard let shell, !shell.isEmpty else { return }
        once.replace(path(shell))
    }

    /// Returns the absolute path of `command`, or throws a message the UI can show as it is.
    public static func resolve(_ command: String) throws -> String { try resolve(command, in: value) }

    /// The same as `resolve`, for a caller that must stay quick (an in-order call). It returns nil while the login
    /// shell is still being read, instead of waiting for it.
    public static func resolveNow(_ command: String) throws -> String? {
        try shared.ifRead.map { try resolve(command, in: $0) }
    }

    /// Returns the absolute path of `command`, or nil when it isn't there. It is for asking whether a command is
    /// installed, where no is a normal answer.
    public static func find(_ command: String) -> String? { find(command, in: value) }

    static func find(_ command: String, in path: String) -> String? {
        let fm = FileManager.default
        if command.contains("/") { return fm.isExecutableFile(atPath: command) ? command : nil }
        return path.split(separator: ":").map { "\($0)/\(command)" }.first { fm.isExecutableFile(atPath: $0) }
    }

    static func resolve(_ command: String, in path: String) throws -> String {
        if let found = find(command, in: path) { return found }
        if command.contains("/") { throw RPCError.invalidParams("\(command) doesn't exist or isn't executable.") }
        throw RPCError.invalidParams(
            "Couldn't find `\(command)`. Install it, or make sure your shell profile adds it to PATH.")
    }

    /// Returns the shell's PATH, then the daemon's own, then the well-known folders that exist.
    static func path(_ shell: String) -> String {
        let home = NSHomeDirectory()
        let known = [
            "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.bun/bin", "\(home)/.npm-global/bin",
            "\(home)/.claude/local", "\(home)/.cargo/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
        ]
        let dirs =
            shell.split(separator: ":").map(String.init)
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + known.filter { FileManager.default.fileExists(atPath: $0) }
        var seen = Set<String>()
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }

    /// Returns the environment the user's terminal would have, printed by `$SHELL -ilc` (`env -0`, between markers, so
    /// what the profile prints itself is left out). The shell is interactive too, because many people set PATH and
    /// export keys in .zshrc. Returns [:] when the shell fails or takes over 8 s, because a slow or prompting profile
    /// must not hold up agents. Returns nil when it couldn't start here (an in-order call, `Subprocess.quickOnly`),
    /// which is not an answer to keep.
    static func shellEnvironment(shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        -> [String: String]?
    {
        let result: Subprocess.Output
        do {
            result = try Subprocess.run(
                [shell, "-ilc", "printf __KELP__; env -0; printf __KELP__"], cwd: NSHomeDirectory(),
                env: ProcessInfo.processInfo.environment, timeLimit: 8)
        } catch is RPCError { return nil } catch { return [:] }   // Refused here, or no such shell.
        let output = String(decoding: result.stdout, as: UTF8.self)
        guard !result.timedOut, let start = output.range(of: "__KELP__"),
            let end = output.range(of: "__KELP__", range: start.upperBound..<output.endIndex)
        else { return [:] }
        var env: [String: String] = [:]
        for entry in output[start.upperBound..<end.lowerBound].split(separator: "\0") {
            guard let equals = entry.firstIndex(of: "="), equals != entry.startIndex else { continue }
            env[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return env
    }

    /// What the login shell exports beyond the daemon's own environment: what the profile set or changed. Left out is
    /// what belongs to that one shell (its folder, depth, last command and tty), PATH, which is built on its own
    /// (`path`), and a new ssh agent's socket when the daemon has one, because a profile that starts an ssh agent
    /// would otherwise point every agent at a new one.
    static func exports(_ shell: [String: String], daemon: [String: String]) -> [String: String] {
        shell.filter { key, value in
            daemon[key] != value && !shellOwn.contains(key) && !(key == "SSH_AUTH_SOCK" && daemon[key] != nil)
        }
    }
    private static let shellOwn: Set = ["PATH", "PWD", "OLDPWD", "SHLVL", "_", "GPG_TTY", "TTY"]

    /// A value read once, by the first caller that needs it. Other callers wait for that read meanwhile, unless they
    /// use `ifRead`. A read that gives nil isn't kept, so the next caller reads again, and until then the PATH lacks
    /// the shell's part.
    final class Once: Sendable {
        private let known = OSAllocatedUnfairLock<String?>(initialState: nil)
        private let reading = NSLock()
        private let read: @Sendable () -> String?
        init(_ read: @escaping @Sendable () -> String?) { self.read = read }

        var ifRead: String? { known.withLock { $0 } }

        func replace(_ path: String) { known.withLock { $0 = path } }

        var value: String {
            if let found = ifRead { return found }
            reading.lock()
            defer { reading.unlock() }
            if let found = ifRead { return found }   // The caller this one waited for has read it.
            guard let found = read() else { return LoginPath.path("") }
            known.withLock { $0 = found }
            return found
        }
    }
}
