import Foundation
import NaturalLanguage

/// A chat's name made short by whole words when its tab or sidebar row is squeezed, instead of cut where the room ends.
/// It stops as soon as the title fits: "the", "a", "an" go; then a first word that names the task (Fix, Почини) when
/// three or more words are left; then what follows ":", "—" or "("; then words from the end, never leaving one like
/// "on" or "при" last. A word still too wide is cut with "…" by the field, as before.
enum TitleWords {
    /// The words of a language the rule knows. Each is lower case.
    struct Words {
        var articles: Set<String> = []
        var tasks: Set<String> = []
        /// Words a title may not end on.
        var linking: Set<String> = []
    }

    static let english = Words(
        articles: ["the", "a", "an"],
        tasks: [
            "fix", "add", "make", "update", "review", "write", "remove", "move", "check", "try", "refactor",
            "implement",
            "investigate", "debug", "show", "build", "find", "rename", "clean", "change", "test"
        ],
        linking: ["on", "in", "for", "to", "with", "from", "at", "of", "and", "or", "by"])
    static let russian = Words(
        tasks: [
            "почини", "исправь", "добавь", "сделай", "обнови", "проверь", "посмотри", "напиши", "убери", "удали",
            "перенеси", "переименуй", "найди", "разберись", "реализуй", "протестируй", "покажи", "собери", "ревью"
        ],
        linking: [
            "в", "во", "на", "при", "для", "с", "со", "к", "по", "о", "об", "от", "из", "у", "за", "под", "над", "и",
            "или", "без", "через"
        ])
    /// Languages written without spaces between words: their titles keep "…".
    static let unspaced: Set<NLLanguage> = [.japanese, .simplifiedChinese, .traditionalChinese, .thai, .khmer, .lao]

    /// The languages a title is told apart in. Left to itself the recognizer takes a short Russian title for
    /// Bulgarian; a title in a language not here is read as the nearest of these.
    static let likely: Set<NLLanguage> = unspaced.union([.english, .russian, .german, .spanish, .french])

    /// What a tab shows of `title`: the whole title if it `fits`, else the first of the rule's shorter forms that does,
    /// else the shortest, for the field to cut.
    static func short(_ title: String, fits: (String) -> Bool) -> String {
        guard !fits(title) else { return title }
        let all = forms(title)
        return all.first(where: fits) ?? all.last ?? title
    }

    /// The rule's shorter forms of `title`, each with fewer of its words, down to the last. None in a language written
    /// without spaces.
    static func forms(_ title: String) -> [String] {
        if let forms = kept.object(forKey: title as NSString) as? [String] { return forms }
        let forms = shorten(title)
        kept.setObject(forms as NSArray, forKey: title as NSString)
        return forms
    }
    // Kept, because telling a title's language takes longer than the rest, and its row and its tab ask over and over.
    // NSCache is thread-safe.
    nonisolated(unsafe) private static let kept = NSCache<NSString, NSArray>()

    private static func shorten(_ title: String) -> [String] {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = Array(likely)
        recognizer.processString(title)
        let language = recognizer.dominantLanguage
        if let language, unspaced.contains(language) { return [] }
        let known = language == .russian ? russian : language == .english ? english : Words()
        var words = title.split(separator: " ").map(String.init), forms: [String] = []
        func add() { forms.append(words.joined(separator: " ")) }
        words = words.enumerated().filter { $0.offset == words.count - 1 || !known.articles.contains(key($0.element)) }
            .map(\.element)
        add()
        if words.count > 2, known.tasks.contains(key(words[0])) { words.removeFirst() }
        add()
        if let cut = forms[1].firstIndex(where: { ":—(".contains($0) }) {
            let head = forms[1][..<cut].trimmingCharacters(in: .whitespaces)
            if !head.isEmpty { words = head.split(separator: " ").map(String.init) }
        }
        add()
        while words.count > 1 {
            words.removeLast()
            while words.count > 1, known.linking.contains(key(words[words.count - 1])) { words.removeLast() }
            add()
        }
        return forms
    }

    private static func key(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
}
