import Foundation

/// Japanese as it is read: the voice knows kana only.
enum Kana {
    /// Particles are written otherwise than they are said.
    private static let particles = ["は": "ワ", "へ": "エ", "を": "オ"]
    private static let long = [("ā", "aa"), ("ī", "ii"), ("ū", "uu"), ("ē", "ee"), ("ō", "oo")]

    /// `text` with its kanji read, as macOS reads them, and the rest as it is.
    static func reading(_ text: String) -> String {
        let all = text as NSString
        let words = CFStringTokenizerCreate(
            nil, text as CFString, CFRange(location: 0, length: all.length), kCFStringTokenizerUnitWordBoundary,
            Locale(identifier: "ja") as CFLocale)
        var read = "", at = 0
        while !CFStringTokenizerAdvanceToNextToken(words).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(words)
            let word = all.substring(with: NSRange(location: range.location, length: range.length))
            read += all.substring(with: NSRange(location: at, length: range.location - at))   // what is no word
            at = range.location + range.length
            read += particles[word] ?? kanji(word, words) ?? word
        }
        return read + all.substring(from: at)
    }

    private static func kanji(_ word: String, _ words: CFStringTokenizer?) -> String? {
        guard word.unicodeScalars.contains(where: \.properties.isIdeographic),
            let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                words, kCFStringTokenizerAttributeLatinTranscription) as? String
        else { return nil }
        return long.reduce(latin) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            .applyingTransform(.latinToKatakana, reverse: false)
    }
}
