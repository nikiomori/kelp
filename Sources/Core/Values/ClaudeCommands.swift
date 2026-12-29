/// What Kelp knows of Claude Code's own slash commands: which open a screen that only its terminal shows, and which
/// leave nothing to show in a chat. Those that print a line or start a turn need no entry here.
/// Limit: a list by hand, as Claude Code doesn't say which is which.
public enum ClaudeCommands {
    /// These open a screen when nothing follows them. Offered in a chat's list too, as Claude Code itself names only
    /// those that work without a terminal.
    public static let screens = [
        "config", "export", "help", "hooks", "ide", "login", "mcp", "memory", "output-style", "permissions", "plugin",
        "privacy-settings", "resume", "rewind", "sandbox", "skills", "status", "tasks", "theme", "usage"
    ]
    /// The same screens by other names, and others less often wanted.
    static let otherScreens: Set<String> = [
        "allowed-tools", "bashes", "bug", "checkpoint", "chrome", "continue", "cost", "desktop", "diff", "feedback",
        "install-github-app", "install-slack-app", "keybindings", "marketplace", "mobile", "plugins", "powerup",
        "release-notes", "remote-control", "remote-env", "settings", "stats", "stickers", "upgrade", "voice"
    ]
    /// Commands of its terminal that open none, which it doesn't name when asked what it offers.
    static let others: Set<String> = [
        "add-dir", "branch", "btw", "copy", "exit", "fork", "logout", "plan", "quit", "restart", "statusline",
        "terminal-setup", "tui", "vim"
    ]
    /// These choose what the chat runs with, which its line under the field shows.
    public static let choices: Set<String> = ["model", "effort"]

    /// The command a message is, by its name and what follows it. nil for words, and for a path ("/Users/me"), which
    /// looks like a command in a folder ("/team/review"): that has to be one of the `known`.
    public static func parse(_ text: String, known: [String] = []) -> (name: String, rest: String)? {
        guard text.hasPrefix("/") else { return nil }
        let word = String(text.dropFirst().prefix { !$0.isWhitespace })
        guard !word.isEmpty, !word.contains("/") || known.contains(word) else { return nil }
        return (word, String(text.dropFirst(word.count + 1).drop(while: \.isWhitespace)))
    }

    /// Whether only the terminal shows what `name` does with nothing after it.
    public static func opensScreen(_ name: String) -> Bool {
        screens.contains(name) || otherScreens.contains(name) || choices.contains(name)
    }

    /// Whether it is one of its terminal's, by the names known here.
    public static func isOwn(_ name: String) -> Bool { opensScreen(name) || others.contains(name) }

    /// The command `name` was most likely meant to be. nil when it is one, `offered` or known here, and when none is
    /// near.
    public static func meant(by name: String, offered: [String]) -> String? {
        let all = offered + screens + choices
        guard !all.contains(name), !isOwn(name) else { return nil }
        return Typo.nearest(name, in: all)
    }
}

public enum Typo {
    /// Returns the one of `keys` that `key` is most likely a typo of: the same but for case, or one to two letters
    /// away.
    public static func nearest(_ key: String, in keys: some Sequence<String>) -> String? {
        let typed = Array(key.lowercased())
        return keys.map { ($0, distance(typed, Array($0.lowercased()))) }.filter { $0.1 <= 2 }
            .min { ($0.1, $0.0) < ($1.1, $1.0) }?.0
    }

    /// The letters to add, remove or change to turn `a` into `b` (Levenshtein).
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var next = [i + 1]
            for (j, y) in b.enumerated() { next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x == y ? 0 : 1))) }
            row = next
        }
        return row[b.count]
    }
}
