import Core
import Foundation

extension AgentTuning {
    /// What `chat`'s agent is to be opened again with once it rests. nil for one that runs with its choice already.
    public static func due(_ chat: Session) -> ChatChoice? { AgentTuning(agent: chat.agent) == nil ? nil : chat.chosen }
}

/// The line of its first screen where each agent says what it runs with.
private enum StartLine {
    /// "  GPT-6 Luna high fast · ~/project". Its parts are the user's to choose, so only a name like its own models'
    /// counts.
    static let codex = HeldRegex(/(?:\n {2}| · )((?:GPT|gpt|codex|o\d)[^·\n]*)/)
    /// "╰──── Grok 4.7 (high) · plan · auto-review ─╯", with no word for a mode that asks. It's there at work too, and
    /// says "plan approval" while it asks about its plan.
    static let grok = HeldRegex(/─ ([^─·\n]+?)(?: · (plan)[^─·\n]*)?(?: · ([a-z-]+))? ─╯/)
    /// "? for shortcuts      auto · Gemini Hydrogen · medium"
    static let antigravity = HeldRegex(/\n\? for shortcuts {2,}([\w -]+?) · ([^\n]+)/)
    /// " ← open sidebar · Plan · Manual Approval · / commands · ? help · tab next tab      gpt-5.4"
    static let copilot = HeldRegex(/\n ← [^\n]*?· (\w+) ·[^\n]*? {3,}(\S[^\n]*)/)
    /// "0.0%/128k (auto)      (openai) gpt-6-luna • high"
    static let pi = HeldRegex(/%\/[\d.]+[kM][^\n]*? {2,}(?:\([^()\n]+\) )?(\S[^\n]*)/)
    /// " π > ◒ GPT-6 Luna > …/project": the sign before the model is its effort. In a terminal that has a Nerd Font's
    /// signs, as Kelp's has, it draws those.
    static let omp = HeldRegex(
        /([⬢⟳⦸○◔◑◒◕◉\u{EC19}\u{F074}\u{F05E}\u{F06D}\u{F0A9E}-\u{F0AA5}]) ([\w.():-]+(?: [\w.():-]+)*)/)
    /// "│ API Key | qwen4-coder-plus (/model to change) │"
    static let qwen = HeldRegex(/\| ([^|\n]+?) \(\/model to change\)/)
    /// A model with its effort after it, as most of them write the two ("gpt-5.4 · Medium").
    static let both = HeldRegex(
        /(\S.*?)[ ·•(]+(?:thinking )?(off|none|minimal|low|medium|high|xhigh|max)\)?(?: fast)?\s*/.ignoresCase())
    static let grokModes: [Substring: ChatSetup.Mode] = ["auto-review": .auto, "always-approve": .bypassPermissions]
    /// oh-my-pi's signs. A model that has no effort, and one that picks it itself, have signs of their own.
    static let signs: [Substring: String] = [
        "⦸": "off", "○": "minimal", "◔": "low", "◑": "medium", "◒": "high", "◕": "xhigh", "◉": "max",
        "\u{F05E}": "off", "\u{F0A9E}": "minimal", "\u{F0A9F}": "low", "\u{F0AA1}": "medium", "\u{F0AA3}": "high",
        "\u{F0AA5}": "xhigh", "\u{F06D}": "max"
    ]
}

extension AgentTuning {
    /// What an agent runs with, read from its `screen` as text without escapes. No file says it before the first turn.
    /// Limit: Cursor's isn't read, nor a line the user put together otherwise.
    public func shown(on screen: String) -> ChatSetup? {
        switch self {
        case .codex:
            screen.matches(of: StartLine.codex.regex).last.map {
                Self.setup($0.1, mode: screen.contains("Plan mode (⇧tab") ? .plan : nil)
            }
        case .grok:
            screen.matches(of: StartLine.grok.regex).last.map { found in
                let mode = found.3.map { StartLine.grokModes[$0] } ?? .manual   // it asks
                return Self.setup(found.1, mode: found.2 == nil ? mode : .plan)
            }
        case .antigravity:
            screen.matches(of: StartLine.antigravity.regex).last.map { found in
                let mode = String(found.1.replacing(" ", with: "-"))
                return Self.setup(found.2, mode: options.first { $0.argv.last == mode }?.mode)
            }
        case .copilot:
            screen.matches(of: StartLine.copilot.regex).last.map { found in
                Self.setup(found.2, mode: options.first { $0.name == found.1 }?.mode)
            }
        case .pi: screen.matches(of: StartLine.pi.regex).last.map { Self.setup($0.1) }
        case .omp:
            screen.matches(of: StartLine.omp.regex).last.map {
                ChatSetup(model: String($0.2), effort: StartLine.signs[$0.1])
            }
        case .qwen: screen.matches(of: StartLine.qwen.regex).last.map { ChatSetup(model: String($0.1)) }
        case .cursor: nil
        }
    }

    private static func setup(_ words: Substring, mode: ChatSetup.Mode? = nil) -> ChatSetup {
        let parts = words.wholeMatch(of: StartLine.both.regex)
        return ChatSetup(
            model: parts.map { String($0.1) } ?? words.trimmingCharacters(in: .whitespaces),
            effort: parts.map { $0.2.lowercased() }, mode: mode)
    }
}
