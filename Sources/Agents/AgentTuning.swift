import Core
import Foundation

/// The agents that take a model, an effort and a mode only as they start, and the options that say so. To change one,
/// Kelp opens the same conversation again with them (`SessionTune`). Claude Code changes on its own screens. Kilo isn't
/// one: it goes on with the model its conversation had, whatever it's started with. Droid wasn't tried.
public enum AgentTuning: String, CaseIterable, Sendable {
    case codex, grok, antigravity, copilot, pi, omp, qwen, cursor

    public init?(agent: String?) {
        guard let agent, let known = Self(rawValue: agent) else { return nil }
        self = known
    }

    /// What `argv` is changed to.
    public struct Change: Sendable, Equatable {
        public var model: String?, effort: String?, mode: ChatSetup.Mode?
        /// The newer model Codex would offer instead of `model` as it starts. Picked on purpose, it needn't ask.
        public var newer: String?
        public init(model: String? = nil, effort: String? = nil, mode: ChatSetup.Mode? = nil) {
            self.model = model
            self.effort = effort
            self.mode = mode
        }
        public init(_ choice: ChatChoice) { self.init(model: choice.model, effort: choice.effort, mode: choice.mode) }
    }

    /// The option that names the conversation to go on with.
    var conversation: String {
        switch self {
        case .codex: "resume"
        case .antigravity: "--conversation"
        case .pi: "--session"
        case .grok, .copilot, .omp, .qwen, .cursor: "--resume"
        }
    }

    /// The efforts it takes for any model. Codex and Antigravity say them for each model instead.
    public var efforts: [String] {
        switch self {
        case .grok: ["low", "medium", "high"]
        case .copilot: ["low", "medium", "high", "xhigh", "max"]
        case .pi, .omp: ["off", "minimal", "low", "medium", "high", "xhigh", "max"]
        case .codex, .antigravity, .qwen, .cursor: []
        }
    }

    /// The modes it offers, each in the agent's own words, as its terminal says them, and with its options. One that
    /// never asks isn't among them. Cursor has none here: an option opens a chat in Plan, but none takes it out again.
    var options: [(mode: ChatSetup.Mode, name: String, argv: [String])] {
        switch self {
        case .codex:
            [
                (.manual, "Ask to approve", ["--sandbox", "workspace-write", "--ask-for-approval", "on-request"]),
                (.auto, "Approve for me", ["--approve-for-me"])
            ]
        case .grok:
            [
                (.manual, "Default", ["--permission-mode", "default"]),
                (.acceptEdits, "Accept edits", ["--permission-mode", "acceptEdits"]),
                (.auto, "Auto", ["--permission-mode", "auto"])   // it forgets "plan" when it goes on with a chat
            ]
        case .antigravity:
            [
                (.acceptEdits, "Accept edits", ["--mode", "accept-edits"]), (.plan, "Plan", ["--mode", "plan"]),
                (.auto, "Auto", ["--mode", "auto"])
            ]
        case .copilot:
            [
                (.manual, "Interactive", ["--mode", "interactive"]), (.plan, "Plan", ["--mode", "plan"]),
                (.auto, "Autopilot", ["--mode", "autopilot"])
            ]
        case .pi, .omp, .qwen, .cursor: []
        }
    }
    public var modes: [ChatSetup.Mode] { options.map(\.mode) }

    /// Whether an agent in its plan mode stays in it when it's opened again with the mode of `choice`. Codex and Grok
    /// go on in theirs, whatever they are started with, and only ⇧⇥ in their terminal ends it. One that has an option
    /// for the plan mode leaves it by those of the others.
    public func keepsPlanning(_ choice: ChatChoice) -> Bool { choice.mode != nil && !modes.contains(.plan) }

    /// The agent's own word for `mode`, also for the one only its terminal sets.
    public func name(_ mode: ChatSetup.Mode) -> String? {
        self == .codex && mode == .bypassPermissions ? "Full access" : options.first { $0.mode == mode }?.name
    }

    private func effort(_ level: String) -> [String] {
        switch self {
        case .codex: ["-c", "model_reasoning_effort=\(level)"]
        case .grok, .copilot: ["--reasoning-effort", level]
        case .pi, .omp: ["--thinking", level]
        case .antigravity: ["--effort", level]
        case .qwen, .cursor: []
        }
    }

    /// Where Codex keeps that it asked about a newer model.
    private static let asked = "notice.model_migrations"

    /// Options an argv may have had for each choice, with whether a value follows. They go when it's made anew.
    public static let modelFlags = ["--model": true, "-m": true]
    static let effortFlags = ["--reasoning-effort": true, "--effort": true, "--thinking": true]
    private var modeFlags: [String: Bool] {
        switch self {
        case .codex:
            [
                "--sandbox": true, "-s": true, "--ask-for-approval": true, "-a": true, "--approve-for-me": false,
                "--dangerously-bypass-approvals-and-sandbox": false, "--yolo": false
            ]
        case .grok: ["--permission-mode": true, "--always-approve": false]
        case .antigravity: ["--mode": true, "--dangerously-skip-permissions": false]
        case .copilot: ["--mode": true, "--autopilot": false, "--plan": false]
        case .pi, .omp, .qwen, .cursor: [:]
        }
    }
    private var conversationFlags: [String: Bool] {
        ["--session-id": true, "--conversation": true, "--session": true, "--resume": true, "-r": true]
            .merging(self == .codex ? [:] : ["--continue": false, "-c": false, "--last": false]) { $1 }
            .merging(self == .cursor ? ["resume": false] : [:]) { $1 }   // "the latest here", a word of its own
    }

    /// Returns `argv` opening `conversation` with `change`; the options it doesn't touch stay. Without a conversation
    /// it opens what it did. What follows `--` was the first message, sent long ago.
    public func argv(_ argv: [String], conversation id: String?, _ change: Change = Change()) -> [String] {
        var out = Array(argv.prefix { $0 != "--" }), opens = id.map { [conversation, $0] } ?? []
        if self == .codex {   // a command of its own, after the options, that takes them too
            let command = out.drop { $0 != "resume" && $0 != "fork" }
            opens += id == nil ? Array(command) : options(after: command)
            out.removeLast(command.count)
        } else if id != nil {
            out = Self.without(conversationFlags, out)
        }
        func clear(_ old: ([String]) -> [String]) { (out, opens) = (old(out), old(opens)) }
        if let model = change.model {
            clear { Self.without(Self.modelFlags, Self.withoutConfig(Self.asked, $0)) }
            out += ["--model", model]
            if let newer = change.newer { out += ["-c", #"\#(Self.asked)={"\#(model)"="\#(newer)"}"#] }
        }
        if let level = change.effort {
            clear {
                self == .codex
                    ? Self.withoutConfig("model_reasoning_effort", $0) : Self.without(Self.effortFlags, $0)
            }
            out += effort(level)
        }
        if let mode = change.mode, let options = options.first(where: { $0.mode == mode })?.argv {
            clear { Self.without(modeFlags, $0) }
            out += options
        }
        return out + opens
    }

    /// The options the user typed after Codex's `resume`, without the conversation and the prompt there. One that isn't
    /// known goes too: what follows it may be the prompt.
    private func options(after command: ArraySlice<String>) -> [String] {
        let flags = Self.codexFlags.merging(Self.modelFlags) { $1 }.merging(modeFlags) { $1 }
        var out: [String] = [], rest = command
        while let word = rest.popFirst() {
            guard let valued = flags[String(word.prefix { $0 != "=" })] else { continue }
            out.append(word)
            if valued, !word.contains("="), let value = rest.popFirst() { out.append(value) }
        }
        return out
    }
    private static let codexFlags = [
        "--config": true, "-c": true, "--profile": true, "-p": true, "--cd": true, "-C": true, "--add-dir": true,
        "--enable": true, "--disable": true, "--local-provider": true, "--oss": false, "--search": false,
        "--no-alt-screen": false, "--no-daemon": false
    ]

    /// What `argv` starts the agent with, as far as it says.
    public func chosen(in argv: [String]) -> Change {
        func value(_ flags: Dictionary<String, Bool>.Keys) -> String? {
            argv.indices.dropLast().last { flags.contains(argv[$0]) }.map { argv[$0 + 1] }
        }
        let config = argv.last { $0.hasPrefix("model_reasoning_effort=") }?.split(separator: "=").last.map(String.init)
        return Change(
            model: value(Self.modelFlags.keys), effort: self == .codex ? config : value(Self.effortFlags.keys),
            mode: options.first { choice in
                argv.indices.contains { argv[$0...].starts(with: choice.argv) }
            }?.mode)
    }

    /// What a chat runs with. Its file (`read`) says it with each answer. Grok's says no mode but that it plans, even
    /// when it was started again and doesn't, and Antigravity's none. Until the agent has `answered` since it
    /// `started`, what `argv` chose counts, and what its screen says (`shown`, nil while it starts): the mode first of
    /// all, as any may be put into another in its terminal.
    /// Limit: a Grok started to accept edits, and put back to asking there, still says it accepts them.
    public func setup(
        _ read: ChatSetup?, argv: [String], started: Date, answered: Bool, shown: @autoclosure () -> ChatSetup?
    ) -> ChatSetup? {
        let now = chosen(in: argv), modeless = self == .grok || self == .antigravity
        let shown = modeless || !answered ? shown() : nil
        // Grok's screen says the same of one that accepts edits as of one that asks.
        let accepts = self == .grok && shown?.mode == .manual && now.mode == .acceptEdits
        // Codex goes on with its plan mode, whatever it's started with, and its screen doesn't say so at work.
        let plans = self == .codex && read?.mode == .plan
        let mode = accepts ? now.mode : plans ? .plan : shown?.mode
        var setup = read ?? ChatSetup()
        if !answered {
            setup.model = now.model ?? setup.model ?? shown?.model
            setup.effort = now.effort ?? setup.effort ?? shown?.effort
            setup.mode = mode ?? now.mode ?? setup.mode
        } else if modeless {
            setup.mode = mode ?? setup.mode ?? now.mode ?? (self == .grok ? .manual : .auto)
        } else if self == .omp, let effort = now.effort, read?.asked.map({ $0 > started }) != true {
            setup.effort = effort   // its file has one only once it's set in its terminal
        }
        return setup == ChatSetup() ? nil : setup
    }

    /// The conversation `argv` names.
    public func conversation(in argv: [String]) -> String? {
        guard let index = argv.lastIndex(of: conversation), index + 1 < argv.count, !argv[index + 1].hasPrefix("-")
        else { return nil }
        return argv[index + 1]
    }

    /// `argv` without `flags`, each with its value when one follows (`--resume` alone opens a picker).
    public static func without(_ flags: [String: Bool], _ argv: [String]) -> [String] {
        var out: [String] = [], rest = argv[...]
        while let word = rest.popFirst() {
            if let valued = flags[word] {
                if valued, rest.first?.hasPrefix("-") == false { rest.removeFirst() }
            } else if !flags.contains(where: { $0.value && $0.key.hasPrefix("--") && word.hasPrefix($0.key + "=") }) {
                out.append(word)
            }
        }
        return out
    }

    private static func withoutConfig(_ key: String, _ argv: [String]) -> [String] {
        var out: [String] = []
        for word in argv {
            if word.hasPrefix(key + "="), ["-c", "--config"].contains(out.last ?? "") {
                out.removeLast()
            } else {
                out.append(word)
            }
        }
        return out
    }
}
