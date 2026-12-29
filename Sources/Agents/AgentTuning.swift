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
    static let modelFlags = ["--model": true, "-m": true]
    static let effortFlags = ["--reasoning-effort": true, "--effort": true, "--thinking": true]
    private var modeFlags: [String: Bool] {
        switch self {
        case .codex:
            [
                "--sandbox": true, "-s": true, "--ask-for-approval": true, "-a": true, "--approve-for-me": false,
                "--dangerously-bypass-approvals-and-sandbox": false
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

    /// Returns `argv` opening `conversation` with `change`; the options it doesn't touch stay. What follows `--` was
    /// the first message, sent long ago.
    public func argv(_ argv: [String], conversation id: String, _ change: Change) -> [String] {
        var out = Array(argv.prefix { $0 != "--" })
        if self == .codex {
            out = Array(out.prefix { $0 != "resume" && $0 != "fork" })
        } else {
            out = Self.without(conversationFlags, out)
        }
        if let model = change.model {
            out = Self.without(Self.modelFlags, Self.withoutConfig(Self.asked, out)) + ["--model", model]
            if let newer = change.newer { out += ["-c", #"\#(Self.asked)={"\#(model)"="\#(newer)"}"#] }
        }
        if let level = change.effort {
            if self == .codex {
                out = Self.withoutConfig("model_reasoning_effort", out)
            } else {
                out = Self.without(Self.effortFlags, out)
            }
            out += effort(level)
        }
        if let mode = change.mode, let options = options.first(where: { $0.mode == mode })?.argv {
            out = Self.without(modeFlags, out) + options
        }
        return out + [conversation, id]
    }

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

    /// What a chat runs with: what its file says (`read`), under what `argv` chose when the agent was started since the
    /// last turn, which the file doesn't say yet. Grok's says no mode but that it plans, and Antigravity's none.
    /// Limit: another mode set in those two's terminal or settings isn't seen.
    public func setup(_ read: ChatSetup?, argv: [String], startedSince: Bool) -> ChatSetup? {
        let now = chosen(in: argv)
        var setup = read ?? ChatSetup()
        if startedSince {
            setup.model = now.model ?? setup.model
            setup.effort = now.effort ?? setup.effort
            setup.mode = now.mode ?? setup.mode
        }
        if setup.mode == nil, self == .grok || self == .antigravity {
            setup.mode = now.mode ?? (self == .grok ? .manual : .auto)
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
    static func without(_ flags: [String: Bool], _ argv: [String]) -> [String] {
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
