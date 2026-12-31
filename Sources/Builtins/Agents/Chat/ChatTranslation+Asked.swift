import Core
import Foundation
import KelpKit

extension ChatTranslation {
    /// What an agent asks in the language `to`, by its words as they were. Empty where it is in that language already.
    static func asked(
        _ asks: AskWords, to: Locale.Language, by translator: Translator
    ) async throws -> [String: String] {
        let says = asks.says.map { ChatMarkdown.Block.text(coded($0), heading: nil) }
        let answers = asks.answers.map { coded($0, asks.command) }
        // Told by all of it: a short answer alone could be in any language.
        guard let from = language(says + answers.map { .text($0, heading: nil) }, [to.minimalIdentifier, "en"]),
            from.languageCode != to.languageCode
        else { return [:] }
        // A word alone comes back as a dictionary has it ("delete, remove"), and a name as the word it is ("Swift").
        // In a sentence a word has one form, and a name stays as it is.
        // Limit: only from English, which agents ask in unless told not to.
        let isEnglish = from.languageCode == .english
        let lines = isEnglish ? answers.map { AttributedString("Answer: ") + $0 } : answers
        let short = asks.answers.filter { isEnglish && $0.split(separator: " ").count <= 2 }
        let all = short.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
        let choice = AttributedString("I choose \(short.count > 1 ? "between " : "")\(all).")
        let known = try await learn(
            sentences(says) + lines + (short.isEmpty ? [] : [choice]), Pair(from: from, to: to), by: translator)

        func plain(_ text: AttributedString?) -> String { text.map { String($0.characters) } ?? "" }
        let names = latin(plain(known[choice]))
        func answer(_ words: String, _ line: AttributedString) -> String {
            let came = plain(known[line])
            guard isEnglish else { return came }
            guard !names.contains(latin(words)), let colon = came.firstIndex(where: { ":：".contains($0) }) else {
                return words
            }
            let told = came[colon...].dropFirst().trimmingCharacters(in: .whitespaces)
            return words.first?.isUppercase == true ? told.prefix(1).uppercased() + told.dropFirst() : told
        }
        let came = told(says, known).map { plain($0.texts.first) } + zip(asks.answers, lines).map(answer)
        return Dictionary(zip(asks.says + asks.answers, came)) { said, _ in said }
    }

    /// The English words of `text`.
    private static func latin(_ text: String) -> String {
        " " + text.split { !$0.isASCII || !($0.isLetter || $0.isNumber) }.joined(separator: " ") + " "
    }

    /// `words` as a line to translate. What is to stay as it is counts as code: what stands in backticks, a path, an
    /// option of a command, and `command` where an answer names it.
    static func coded(_ words: String, _ command: String? = nil) -> AttributedString {
        let parts = words.split(whereSeparator: \.isWhitespace)
        var code = words.matches(of: /`[^`]+`/).map(\.range)
        code += parts.filter { $0.contains(/^--?[A-Za-z]/) }.map { $0.startIndex..<$0.endIndex }
        code += command.flatMap { named($0, in: parts) }.map { [$0] } ?? []
        var line = AttributedString(words)
        for range in code.compactMap({ Range($0, in: line) }) { line[range].inlinePresentationIntent = .code }
        for (range, _) in ChatWords.paths(line) { line[range].inlinePresentationIntent = .code }
        return line
    }

    /// Where the words of an answer name `command` or how it begins: "touch *", "npm run build". One word of it alone
    /// may be any word, so that counts only at the answer's end or before "commands".
    private static func named(_ command: String, in parts: [Substring]) -> Range<String.Index>? {
        func bare(_ part: Substring) -> String { part.trimmingCharacters(in: CharacterSet(charactersIn: "'\"“”‘’:,.")) }
        let words = command.split(whereSeparator: \.isWhitespace).map(bare)
        guard let first = parts.lastIndex(where: { bare($0) == words.first }) else { return nil }
        let named = parts[first...].prefix { words.contains(bare($0)) || $0.contains("*") }
        let next = parts[named.endIndex...].first
        guard let last = named.last, named.count > 1 || next == nil || next?.hasPrefix("command") == true else {
            return nil
        }
        return parts[first].startIndex..<last.endIndex
    }
}
