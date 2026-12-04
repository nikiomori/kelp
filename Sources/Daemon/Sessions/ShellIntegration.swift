import Agents
import Core
import Foundation

/// Kelp's shell integration (Resources/kelp-shell.*): a terminal's shell marks its prompt and each command (OSC 133,
/// `ShellMarks`), which gives the terminal's tab its working, done and failed marks (`ShellCommand`). It starts through
/// the shell's environment and arguments only, from scripts in Kelp's home: no file of the user's is written, and their
/// own startup files run as they would. The terminal gets a tag of its own for the marks and a token for programs'
/// ways back (OSC 7577, `ProgramResume`), new and random each time it starts.
/// Limit: only a terminal's zsh, bash or fish on this Mac; one on a host, in a machine, a container or tmux marks
/// nothing.
enum ShellIntegration {
    /// Returns the command line that starts `argv` with the integration when it is a terminal's login shell here
    /// (`[shell, "-l"]`), and adds what it needs to `env`. Anything else is returned as it is.
    static func start(_ argv: [String], _ manifest: AgentManifest, env: inout [String: String], root: URL) -> [String] {
        guard manifest.id == Session.shellAgent, argv.dropFirst() == ["-l"], let run = integrated(argv, &env, root)
        else { return argv }
        env[ShellMarks.tagVariable] = ProgramResume.token()
        env[ProgramResume.tokenVariable] = ProgramResume.token()
        return run
    }

    /// The command line that starts `argv`'s shell with Kelp's script for it, which adds to `env`. nil for a shell Kelp
    /// has none for, or when the script couldn't be written.
    private static func integrated(_ argv: [String], _ env: inout [String: String], _ root: URL) -> [String]? {
        guard let shell = argv.first else { return nil }
        let dir = root.appendingPathComponent("shell"), daemon = ProcessInfo.processInfo.environment
        switch (shell as NSString).lastPathComponent {
        case "zsh":
            // zsh reads .zshenv from ZDOTDIR first; Kelp's puts the user's ZDOTDIR back before anything else.
            guard install("zsh", at: dir.appendingPathComponent("zsh/.zshenv")) else { return nil }
            if let theirs = env["ZDOTDIR"] ?? daemon["ZDOTDIR"] { env["KELP_ZDOTDIR"] = theirs }
            env["ZDOTDIR"] = dir.appendingPathComponent("zsh").path
            return argv
        case "bash":
            // A startup file of its own makes it a bash that isn't a login one: the script reads the login files.
            let file = dir.appendingPathComponent("kelp.bash")
            return install("bash", at: file) ? [shell, "--rcfile", file.path] : nil
        case "fish":
            let data = dir.appendingPathComponent("fish")
            guard install("fish", at: data.appendingPathComponent("fish/vendor_conf.d/kelp.fish")) else { return nil }
            let theirs = env["XDG_DATA_DIRS"] ?? daemon["XDG_DATA_DIRS"]
            if let theirs { env["KELP_XDG_DATA_DIRS"] = theirs }
            env["XDG_DATA_DIRS"] = data.path + ":" + (theirs ?? "/usr/local/share:/usr/share")
            return argv
        default: return nil
        }
    }

    /// Writes Kelp's script for `shell` at `url`, unless it is there as it is. False when it couldn't be, and the shell
    /// then starts without it.
    private static func install(_ shell: String, at url: URL) -> Bool {
        guard let script = Paths.resource("kelp-shell", shell) else { return false }
        if String(contentsIfAny: url) == script { return true }
        let wrote: Void? = Log.session.attempt("writing Kelp's \(shell) integration") {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try script.write(to: url, atomically: true, encoding: .utf8)
        }
        return wrote != nil
    }
}
