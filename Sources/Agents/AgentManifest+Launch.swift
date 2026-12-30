import Core
import Foundation

// The command an agent starts with: with a model, an effort, or the conversation to go on with.

extension AgentManifest {
    public var commandLine: [String] { [command] + args }

    /// Full argv for a launch with the chosen options.
    public func argv(
        model: String? = nil, effort: String? = nil, mode: ChatSetup.Mode? = nil, resume: Bool = false
    ) -> [String] {
        var launch = commandLine
        if let model, !model.isEmpty, let flag = modelFlag {
            // A bare invocation opens a chat too, but these CLIs take --model on its subcommand, not at the root.
            // Settings may already have selected a subcommand explicitly.
            if args.isEmpty {
                if id == "goose" { launch.append("session") }
                if id == "kiro" { launch.append("chat") }
            }
            launch = AgentTuning.without(AgentTuning.modelFlags, launch) + [flag, model]
        }
        let extra = effort.flatMap { effortArgs[$0] }
        if let extra { launch += extra }
        // The mode, and the effort of one whose preset has no options for it, go in the place of those the user's own
        // options have: Codex and Grok don't start with an option given twice.
        if let tuning = AgentTuning(agent: id) {
            let level = extra == nil && effort.map(tuning.efforts.contains) == true ? effort : nil
            if level != nil || mode != nil {
                launch = tuning.argv(launch, conversation: nil, .init(effort: level, mode: mode))
            }
        } else if id == Session.claudeAgent, let mode, Self.claudeStarts.contains(mode) {
            let word = mode == .manual ? "default" : mode.rawValue
            launch = AgentTuning.without(Self.claudeModes, launch) + ["--permission-mode", word]
        }
        if resume { launch += resumeArgs }
        return launch
    }

    /// The modes Claude Code is started in. One that asks for nothing is for the user's own options to say.
    public static let claudeStarts: [ChatSetup.Mode] = [.manual, .acceptEdits, .plan, .auto]
    private static let claudeModes = ["--permission-mode": true, "--dangerously-skip-permissions": false]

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

    /// `argv` with the model and effort its chat runs with, by its file (`read`) and what was `chosen` in it. Claude
    /// Code opens a chat again with its last model, but not with an effort set for that chat alone. The model it was
    /// started with is still in `argv`, and would win over the one it was changed to.
    public func keeping(_ read: ChatSetup?, chosen: ChatChoice?, _ argv: [String]) -> [String] {
        var argv = argv, now = read ?? ChatSetup()
        let unanswered = chosen.flatMap { now.answers($0) ? nil : $0 }
        now.follow(chosen)
        if let model = unanswered?.model, let flag = modelFlag {
            argv = AgentTuning.without(AgentTuning.modelFlags, argv) + [flag, model]
        } else if let model = now.model?.lowercased(),
            let at = argv.indices.dropLast().last(where: { AgentTuning.modelFlags[argv[$0]] != nil }),
            // "opusplan" and "opus[1m]" say more than the file's name of the model does.
            models.contains(argv[at + 1]) || argv[at + 1].hasPrefix("claude-") && !argv[at + 1].contains("["),
            !model.contains(argv[at + 1])
        {
            argv = AgentTuning.without(AgentTuning.modelFlags, argv)
        }
        if let options = now.effort.flatMap({ effortArgs[$0] }) {
            argv = AgentTuning.without(AgentTuning.effortFlags, argv) + options
        }
        return argv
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
