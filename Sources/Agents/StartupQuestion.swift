import Core
import Foundation

/// Questions an agent asks before its prompt is usable: "do you trust this folder?" and numbered menus ("New MCP server
/// found…", "❯ 1. Yes"). Their default is usually "Yes", so whatever types into the agent — a launch prompt, the hidden
/// usage probe — must not press Enter while one is on screen. Each check takes `screen`, the recent output with escapes
/// stripped.
public enum StartupQuestion {
    /// The trust question, or Crush's in a new project: "Would you like to initialize this project?  Yep!  Nope". A
    /// letter answers that one, so a prompt's own "y" did.
    private static let asked = try? NSRegularExpression(
        pattern: AgentManifest.trust.pattern + "|(?i:would you like to initialize this project)")

    /// Puts a menu's options on lines of their own. tmux draws a menu with cursor moves, not line ends, between the
    /// options, so they arrive as one line.
    public static func optionsOnLines(_ screen: String) -> String {
        screen.replacing(/\s(?=\d{1,2}\.\s)/, with: "\n")
    }

    /// Whether the words of the trust question, or of Crush's own, are on screen.
    public static func trustAsked(_ screen: String) -> Bool {
        asked?.firstMatch(in: screen, range: NSRange(screen.startIndex..., in: screen)) != nil
    }

    /// The trust question by one name. Each agent words it in its own way, and what it reports of it in another.
    public static let trust = "Trust this folder?"
    /// `asked`, or that name if it is the trust question.
    public static func named(_ asked: String) -> String {
        let isTrust =
            /(?i)(do you )?trust (the (contents|files) (of|in) )?(this|project) (folder|directory|project|workspace)\??/
        return asked.wholeMatch(of: isTrust) == nil ? asked : trust
    }

    /// Whether a numbered menu with its cursor is on screen. The input box's own "❯" is followed by text, not "1.", and
    /// once a menu
    /// is answered the newer cursor is the input box's.
    public static func menuOpen(_ screen: String) -> Bool {
        guard let option = AgentManifest.AutoAnswer.optionAtCursor(screen) else { return false }
        return option.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil
    }

    /// Whether the lowest cursor on the drawn `screen` is the input box's. A numbered one over it is no menu then, but
    /// a message in the agent's history, which has the box's own mark ("› 1. fix the tests").
    public static func inputBoxIsLast(on screen: String) -> Bool {
        let last = screen.split(separator: "\n").last { $0.contains(/^[\s│┃║]*[❯›]/) }
        return last?.contains(/^[\s│┃║]*[❯›]\s*\d+\.\s/) == false
    }

    /// The row of an agent that has no account, or no provider, to work with.
    public static let notSignedIn = "Not signed in"
    /// What such an agent has at the start of a line of its first screen. Grok, Qwen Code and Antigravity report it
    /// (`kind=auth`), and Claude Code answers a message with it.
    private static let signIns = [
        Session.codexAgent: "Choose how you want to use Codex", "copilot": "Please use /login to sign in",
        "crush": "To start, let's choose a provider and model", "cursor": "Press any key to log in",
        "droid": "Please login with your Factory account", "fx": "Welcome to fx",
        "hermes": "It looks like Hermes isn't configured yet", "kilo": "Connect a provider",
        "omp": "Sign in to your providers", "opencode": "Connect an integration",
        "pi": "Warning: No models available"
    ]
    /// Those with a prompt all the same. The words stay above it after a sign-in, which starts with a key typed there.
    private static let havePrompt: Set = ["copilot", "pi"]

    /// Whether `printed`, by `agent` as it started, has its words for that.
    public static func saysSignIn(_ printed: Data, agent: String) -> Bool {
        signIns[agent].map { says($0, in: printed) } == true
    }

    /// Whether `agent` asks there whether to go on with the goal of the chat it was opened with. Codex does when that
    /// was stopped, got stuck or ran into the plan's limit.
    public static func asksOfGoal(_ printed: Data, agent: String) -> Bool {
        agent == Session.codexAgent && says("Resume paused goal?", in: printed)
    }

    /// In a wide terminal Codex moves the cursor from each word to the next. Without the first one there is nothing to
    /// take the escapes out for.
    private static func says(_ words: String, in printed: Data) -> Bool {
        printed.range(of: Data(words.prefix { $0 != " " }.utf8)) != nil
            && StatusDetector.stripANSI(String(decoding: printed, as: UTF8.self)).contains(words)
    }

    /// The sign-in `agent` waits for on its drawn `screen`, as a question with no answers but its terminal's. `typed`:
    /// something was typed since it started.
    public static func signIn(on screen: String, agent: String, typed: Bool) -> AgentMenu? {
        guard let words = signIns[agent], !typed || !havePrompt.contains(agent) else { return nil }
        let frame = CharacterSet.whitespaces.union(.init(charactersIn: "│┃║"))
        let isShown = screen.split(separator: "\n").contains { $0.trimmingCharacters(in: frame).hasPrefix(words) }
        return isShown ? AgentMenu(options: [], question: notSignedIn, isSignIn: true) : nil
    }
}

extension AgentMenu {
    /// The trust question by its one name. Codex's other answer names a place that only its terminal has, "Back to
    /// Agent Command Center": here it is the no that it stands for.
    mutating func readTrust() {
        guard question.map(StartupQuestion.named) == StartupQuestion.trust else { return }
        question = StartupQuestion.trust
        for at in options.indices where options[at].label.hasPrefix("Back to ") { options[at].label = "Don't trust" }
    }
}
