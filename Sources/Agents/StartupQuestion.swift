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

    /// Whether a numbered menu with its cursor is on screen. The input box's own "❯" is followed by text, not "1.", and
    /// once a menu
    /// is answered the newer cursor is the input box's.
    public static func menuOpen(_ screen: String) -> Bool {
        guard let option = AgentManifest.AutoAnswer.optionAtCursor(screen) else { return false }
        return option.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil
    }
}
