import Carbon
import Foundation

/// The language the microphone listens in, and calls are held in: the keyboard's, as the Mac's own dictation has it, or
/// the one chosen in the button's menu.
enum VoiceLanguage {
    private static let key = "voice.language"
    /// nil follows the keyboard.
    @MainActor static var chosen: String? {
        get { UserDefaults.standard.string(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    /// The user's languages, each once.
    static var all: [Locale] {
        Locale.preferredLanguages.map(Locale.init(identifier:)).reduce(into: []) { all, one in
            if !all.contains(where: { $0.language.languageCode == one.language.languageCode }) { all.append(one) }
        }
    }

    @MainActor static var now: Locale { pick(chosen: chosen, keyboard: keyboard, mine: Locale.preferredLanguages) }

    /// As the models have it.
    @MainActor static var code: String { now.language.languageCode?.identifier ?? "en" }

    /// The keyboard says only "en": how the user has the language, if it is one of theirs, says which English.
    static func pick(chosen: String?, keyboard: String?, mine: [String]) -> Locale {
        func code(_ id: String) -> String? { Locale.Language(identifier: id).languageCode?.identifier }
        guard let wanted = chosen ?? keyboard else { return Locale(identifier: mine.first ?? "en") }
        return Locale(identifier: mine.first { code($0) == code(wanted) } ?? wanted)
    }

    @MainActor private static var keyboard: String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let languages = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages)
        else { return nil }
        return (Unmanaged<CFArray>.fromOpaque(languages).takeUnretainedValue() as? [String])?.first
    }
}
