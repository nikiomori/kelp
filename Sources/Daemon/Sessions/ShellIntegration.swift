import Agents
import Core
import Foundation

/// Kelp's shell integration (Resources/kelp-shell.*): a terminal's shell marks its prompt and each command (OSC 133,
/// `ShellMarks`), which gives the terminal's tab its working, done and failed marks (`ShellCommand`). It starts through
/// the shell's environment and arguments only, from scripts in Kelp's home: no file of the user's is written, and their
/// own startup files run as they would.
/// Limit: only a terminal's zsh, bash or fish on this Mac; one on a host, in a machine, a container or tmux marks
/// nothing.
enum ShellIntegration {
    /// Returns the command line that starts `argv` with the integration when it is a terminal's login shell here
    /// (`[shell, "-l"]`), and adds what it needs to `env`. Anything else is returned as it is.
    static func start(_ argv: [String], _ manifest: AgentManifest, env: inout [String: String], root: URL) -> [String] {
        guard manifest.id == Session.shellAgent, let shell = argv.first, argv.dropFirst() == ["-l"] else { return argv }
        let dir = root.appendingPathComponent("shell"), daemon = ProcessInfo.processInfo.environment
        switch (shell as NSString).lastPathComponent {
        case "zsh":
            // zsh reads .zshenv from ZDOTDIR first; Kelp's puts the user's ZDOTDIR back before anything else.
            guard install("zsh", at: dir.appendingPathComponent("zsh/.zshenv")) else { return argv }
            if let theirs = env["ZDOTDIR"] ?? daemon["ZDOTDIR"] { env["KELP_ZDOTDIR"] = theirs }
            env["ZDOTDIR"] = dir.appendingPathComponent("zsh").path
            return argv
        case "bash":
            // A startup file of its own makes it a bash that isn't a login one: the script reads the login files.
            let file = dir.appendingPathComponent("kelp.bash")
            return install("bash", at: file) ? [shell, "--rcfile", file.path] : argv
        case "fish":
            let data = dir.appendingPathComponent("fish")
            guard install("fish", at: data.appendingPathComponent("fish/vendor_conf.d/kelp.fish")) else { return argv }
            let theirs = env["XDG_DATA_DIRS"] ?? daemon["XDG_DATA_DIRS"]
            if let theirs { env["KELP_XDG_DATA_DIRS"] = theirs }
            env["XDG_DATA_DIRS"] = data.path + ":" + (theirs ?? "/usr/local/share:/usr/share")
            return argv
        default: return argv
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
