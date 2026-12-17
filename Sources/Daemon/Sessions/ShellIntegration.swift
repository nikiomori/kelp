import Agents
import Core
import Foundation

/// Kelp's shell integration (Resources/kelp-shell.*): a terminal's shell marks its prompt and each command (OSC 133,
/// `ShellMarks`), which gives the terminal's tab its working, done and failed marks (`ShellCommand`). It starts through
/// the shell's environment and arguments only, from scripts in Kelp's home: no file of the user's is written, and their
/// own startup files run as they would. The terminal gets a tag of its own for the marks and a token for programs'
/// ways back (OSC 7577, `ProgramResume`), new and random each time it starts. A terminal on a host starts its shell
/// there the same way (`onHost`), from the scripts in Kelp's folder on the host (`HostKelp.setup`), which also put
/// Kelp's `kelp` there first on PATH once the login files have run.
/// Limit: only a terminal's zsh, bash or fish; one in a machine, a container or tmux marks nothing. On a host, the tab
/// is named after the project's folder rather than the one the shell is in, and programs' ways back aren't taken.
enum ShellIntegration {
    /// Each shell's script, and where it goes in Kelp's `shell` folder, here (`integrated`) and on a host (`onHost`).
    static let scripts = [("zsh", "zsh/.zshenv"), ("bash", "kelp.bash"), ("fish", "fish/fish/vendor_conf.d/kelp.fish")]

    /// Returns the command line that starts `argv` with the integration when it is a terminal's login shell here
    /// (`[shell, "-l"]`), and adds what it needs to `env`. Anything else is returned as it is.
    static func start(_ argv: [String], _ manifest: AgentManifest, env: inout [String: String], root: URL) -> [String] {
        guard manifest.id == Session.shellAgent, argv.dropFirst() == ["-l"], let run = integrated(argv, &env, root)
        else { return argv }
        tag(&env)
        // The agents typed there are chats (`SessionTyped`): which commands, and the `kelp` that asks.
        if let kelp = PTY.trampoline {
            let agents = AgentManifest.load(dir: Paths.agents(in: root)).compactMap(\.typedName)
            (env["KELP_AGENTS"], env["KELP_AGENTS_BIN"]) = (Set(agents).sorted().joined(separator: " "), kelp)
        }
        return run
    }

    /// Gives a terminal its own tag for the marks and token for programs' ways back.
    static func tag(_ env: inout [String: String]) {
        env[ShellMarks.tagVariable] = ProgramResume.token()
        env[ProgramResume.tokenVariable] = ProgramResume.token()
    }

    /// The sh that starts a terminal's login shell on a host with Kelp's script for it, from Kelp's folder there
    /// (`dir`). Only the host knows its shell, so the script is picked there by `$SHELL`, as `integrated` picks it
    /// here; KELP_BIN tells the script where Kelp's `kelp` is. Any other shell starts as before, without the tag and
    /// token.
    static func onHost(_ dir: String) -> String {
        let script = """
            d=$1/shell
            export KELP_BIN="$1/bin"
            s=${SHELL##*/}
            if [ "$s" = zsh ]
            then
              [ -z "${ZDOTDIR+x}" ] || export KELP_ZDOTDIR="$ZDOTDIR"
              export ZDOTDIR="$d/zsh"
              exec "$SHELL" -l
            elif [ "$s" = bash ]
            then
              exec "$SHELL" --rcfile "$d/kelp.bash"
            elif [ "$s" = fish ]
            then
              [ -z "${XDG_DATA_DIRS+x}" ] || export KELP_XDG_DATA_DIRS="$XDG_DATA_DIRS"
              export XDG_DATA_DIRS="$d/fish:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
              exec "$SHELL" -l
            fi
            unset KELP_BIN \(ShellMarks.tagVariable) \(ProgramResume.tokenVariable)
            \(RemoteHost.loginShell)
            """
        // In sh, whatever the login shell that runs this line is (fish or csh read no `if … then`).
        return "exec sh -c " + ShellQuote.word(script) + " sh " + ShellQuote.word(dir)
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
