import Foundation

/// A chat in the reader's language: which language that is, and which chats show in it. The window and the phone share
/// the switch, which the window keeps in the UI state.
public enum ChatLanguage {
    /// The language a whole chat is read in: the first of the Mac's that isn't English. nil when there is none.
    /// Limit: agents write English unless asked not to; one that doesn't is translated text by text.
    public static func reading(_ mine: [String] = Locale.preferredLanguages) -> Locale.Language? {
        all(mine).first { $0.languageCode != .english }
    }

    /// The Mac's languages without their region: macOS names one after where the person lives (en-UA), and its
    /// translator doesn't know such a pair.
    /// Limit: so a Portuguese reader gets the translator's own choice of Brazil or Portugal.
    public static func all(_ mine: [String]) -> [Locale.Language] {
        mine.map(Locale.Language.init(identifier:)).map {
            Locale.Language(languageCode: $0.languageCode, script: $0.script)
        }
    }

    /// Whether the chat `id` shows in it, by the state under `StateKeys.chatTranslated` and `chatTranslatesNew`: its
    /// own switch is on, or it was started after the switch was last put, and put on, in any chat.
    public static func translates(_ id: String, started: Date, chats: JSONValue?, new: JSONValue?) -> Bool {
        if chats?[id]?.bool == true { return true }
        guard new?["on"]?.bool == true, let since = new?["since"]?.number else { return false }
        return started.timeIntervalSince1970 > since
    }
}
