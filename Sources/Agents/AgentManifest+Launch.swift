import Foundation

// The command an agent starts with: with a model, an effort, or the conversation to go on with.

extension AgentManifest {
    public var commandLine: [String] { [command] + args }

    /// Full argv for a launch with the chosen options.
    public func argv(model: String? = nil, effort: String? = nil, resume: Bool = false) -> [String] {
        var launch = commandLine
        if let model, !model.isEmpty, let flag = modelFlag {
            // A bare invocation opens a chat too, but these CLIs take --model on its subcommand, not at the root.
            // Settings may already have selected a subcommand explicitly.
            if args.isEmpty {
                if id == "goose" { launch.append("session") }
                if id == "kiro" { launch.append("chat") }
            }
            launch += [flag, model]
        }
        if let effort, let extra = effortArgs[effort] { launch += extra }
        if resume { launch += resumeArgs }
        return launch
    }

    /// True when `argv` already names the conversation to continue.
    public func resumes(_ argv: [String]) -> Bool {
        resumeIdFlag.map(argv.contains) == true || (!resumeArgs.isEmpty && argv.contains(where: resumeArgs.contains))
            || AgentTuning(agent: id)?.conversation(in: argv) != nil
    }

    /// Returns `argv` changed to continue its conversation: by the pinned id when there is one, or else by the agent's
    /// "latest here" arguments.
    public func resuming(_ argv: [String]) -> [String] {
        if let pin = sessionIdFlag, let resume = resumeIdFlag, let index = argv.firstIndex(of: pin),
            index + 1 < argv.count
        {
            var resumed = argv
            resumed[index] = resume
            return resumed
        }
        return resumes(argv) ? argv : argv + resumeArgs
    }

    /// Returns `argv` pinned to `conversation`, the one the agent is writing now (Claude Code's /resume or /clear
    /// switched to it), so that a wake or restart brings back that conversation. `argv` stays unchanged when it already
    /// names that conversation, or names none.
    public func following(_ argv: [String], conversation: String) -> [String] {
        guard let pin = sessionIdFlag, let resume = resumeIdFlag,
            let index = argv.lastIndex(where: { $0 == pin || $0 == resume }),
            index + 1 < argv.count,
            argv[index + 1].lowercased() != conversation.lowercased()
        else { return argv }
        var pinned = argv
        pinned[index] = pin
        pinned[index + 1] = conversation   // a wake resumes this id once it's on disk, or else starts it
        pinned.removeAll { $0 == "--fork-session" }   // the fork `forking` asked for exists now
        return pinned
    }

    /// Returns `argv` changed to continue a copy of its conversation (a session copied to another home, `HomeSeed`),
    /// leaving the conversation it names as it is. `following` drops the flag once the copy is made. Returns nil when
    /// no id is pinned, or when the agent can't fork.
    public func forking(_ argv: [String]) -> [String]? {
        guard transcript == .claude, let pin = sessionIdFlag, let resume = resumeIdFlag,
            argv.contains(pin) || argv.contains(resume)
        else { return nil }
        return resuming(argv) + ["--fork-session"]
    }
}
