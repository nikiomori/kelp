// What translates a page's sentences: macOS, on this Mac.
import AppKit
import NaturalLanguage
import Translation

/// What translates. Tests have one of their own.
struct TranslationEngine: Sendable {
    /// `slow`: it can, and the Mac could download models that are quicker.
    enum State: Sendable { case ready, slow, toDownload, unknown }
    /// A piece of a text: between its links, or in one of them.
    struct Part: Sendable, Equatable {
        /// Its place among the page's; `plain` in a translation, where the words between links may stand anywhere.
        var index = Self.plain
        var text: String
        /// In a link, bold or code, which stays one in the translation.
        var held = false
        /// Code or a footnote's number: it stays as it is.
        var fixed = false
        /// The link's address ends in the same word, as one to a person or a repository does.
        var named = false
        static let plain = -1

        var hasWords: Bool { !fixed && text.contains(where: \.isLetter) }
    }
    /// A sentence or more. Translated, its parts are in the order the other language has them in.
    struct Words: Sendable, Equatable {
        let id: Int, parts: [Part]
    }
    var state: @Sendable (_ from: String, _ to: String) async -> State
    /// Tells each translation as it comes, with every held part of its words once.
    var run:
        @Sendable (_ words: [Words], _ from: String, _ to: String, _ each: @MainActor (Words) -> Void) async throws ->
            Void

    /// macOS's own. Limit: before 26.4 it takes no links in a sentence, so there is none there.
    static var system: TranslationEngine? {
        guard #available(macOS 26.4, *) else { return nil }
        return TranslationEngine(
            state: { from, to in
                let (state, _) = await Self.strategy(from, to)
                return state
            },
            run: { words, from, to, each in
                let (_, strategy) = await Self.strategy(from, to)
                let session = TranslationSession(
                    installedSource: .init(identifier: from), target: .init(identifier: to),
                    preferredStrategy: strategy)
                for one in words {
                    var parts: [Part] = []
                    for sentence in Self.sentences(one.parts, in: from) {
                        parts += try await Self.translate(sentence, from, to) {
                            let done = try await session.translate($0)
                            return done.attributedTargetText ?? AttributedString(done.targetText)
                        }
                    }
                    await each(Words(id: one.id, parts: parts))
                }
            })
    }

    /// The quick models if the Mac has them, else the careful ones, which are slower and at times make words up.
    @available(macOS 26.4, *)
    private static func strategy(_ from: String, _ to: String) async -> (State, TranslationSession.Strategy) {
        let from = Locale.Language(identifier: from), to = Locale.Language(identifier: to)
        let quick = await LanguageAvailability(preferredStrategy: .lowLatency).status(from: from, to: to)
        if quick == .installed { return (.ready, .lowLatency) }
        if await LanguageAvailability(preferredStrategy: .highFidelity).status(from: from, to: to) == .installed {
            return (quick == .supported ? .slow : .ready, .highFidelity)
        }
        return (quick == .supported ? .toDownload : .unknown, .lowLatency)
    }

    // MARK: a sentence

    /// A sentence in the other language, with the spaces around it that it had. `model` translates a text and keeps its
    /// links on the words they became.
    static func translate(
        _ parts: [Part], _ from: String, _ to: String, by model: (AttributedString) async throws -> AttributedString
    ) async throws -> [Part] {
        var sentence = parts
        for (at, part) in parts.enumerated() where part.named && part.held {
            sentence[at].fixed = await isName(part.text, from, named: true)
        }
        let whole = sentence.map(\.text).joined(), said = whole.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sentence.contains(where: \.hasWords), !isIn(to, said, from) else { return asItWas(sentence) }
        if !said.contains(where: \.isWhitespace), let only = sentence.first(where: \.hasWords), only.text.contains(said)
        {
            return sentence.contains { $0.held && $0.index != only.index }
                ? asItWas(sentence)   // an icon's letters beside a word, or such
                : spaced([place(only, try await word(said, from, to, only.named, by: model))], as: whole)
        }
        if let known = PageLabels.label(said, from, to), let only = sentence.first(where: { $0.text.contains(said) }) {
            return spaced([place(only, known)], as: whole)
        }
        let text = try await model(join(sentence))
        var came = split(text, as: sentence)
        if came == nil {   // a link got lost, at times all of them: what it says by itself is somewhere in there
            var alone: [Int: String] = [:]
            let marked = Set(text.runs.compactMap { number($0.link) })
            for part in sentence where part.held && part.hasWords && !marked.contains(part.index) {
                let said = AttributedString(part.text.trimmingCharacters(in: .whitespacesAndNewlines))
                alone[part.index] = String(try await model(said).characters)
            }
            came = split(text, as: sentence, alone: alone)
            if came == nil {   // or with all else marked too, what stands where it was is known
                came = split(try await model(join(sentence, all: true)), as: sentence, all: true)
            }
            // A link on the words beside its own is better than a sentence in pieces.
            came = came ?? split(text, as: sentence, alone: alone, guess: true)
        }
        if came == nil {   // code got lost: part by part it reads worse, but all of it is there
            var parts: [Part] = []
            for part in sentence {
                let text = part.hasWords ? String(try await model(AttributedString(part.text)).characters) : part.text
                parts += spaced(cased([place(part, text)], as: part.text, to), as: part.text)
            }
            came = parts
        }
        return spaced(cased(came ?? [], as: said, to), as: whole)
    }

    static func place(_ part: Part, _ text: String) -> Part {
        Part(index: part.held ? part.index : Part.plain, text: text, held: part.held, fixed: part.fixed)
    }
    private static func asItWas(_ sentence: [Part]) -> [Part] { sentence.map { place($0, $0.text) } }

    /// Whether a text is in the language already, as a quote or a comment may be.
    static func isIn(_ language: String, _ text: String, _ from: String) -> Bool {
        // With words of two scripts it is in neither: a Latin name or two would make a Russian sentence English.
        let latin = text.count { $0.isLetter && $0.unicodeScalars.allSatisfy { $0.value < 0x250 } }
        guard text.count >= 20, latin == 0 || latin == text.count(where: \.isLetter) else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [from, language].map { NLLanguage(PageTranslation.base($0)) }
        recognizer.processString(text)
        return recognizer.dominantLanguage.map { PageTranslation.base($0.rawValue) } == PageTranslation.base(language)
    }

    /// A word by itself, mostly a button's.
    private static func word(
        _ word: String, _ from: String, _ to: String, _ named: Bool,
        by model: (AttributedString) async throws -> AttributedString
    ) async throws -> String {
        if let known = PageLabels.label(word, from, to) { return known }
        if await isName(word, from, named: named) { return word }
        // A bare word gets all a dictionary has for it ("to load, to have loaded"). As a sentence it gets one word.
        let isOpen = word.last?.isLetter == true
        let asked = isOpen ? word.prefix(1).uppercased() + word.dropFirst() + "." : word
        var came = String(try await model(AttributedString(asked)).characters)
        if isOpen { came = came.trimmingCharacters(in: CharacterSet(charactersIn: ".。 ")) }
        // Short ones are names, as "UK" is.
        if word.count > 3, word == word.uppercased(), word != word.lowercased() { return came.uppercased() }
        return cased([Part(text: came)], as: word, to).map(\.text).joined()
    }

    /// "ghostty-org", "v1.2", "TypeScript": no word of the language.
    /// Limit: one without such marks is told from a word only in English, where the Mac's dictionary is sure.
    @MainActor static func isName(_ word: String, _ from: String, named: Bool = false) -> Bool {
        let inside = word.trimmingCharacters(in: .punctuationCharacters)
        if inside.contains(where: { $0.isNumber || "._/@#".contains($0) }) { return true }
        if zip(inside, inside.dropFirst()).contains(where: { $0.isLowercase && $1.isUppercase }) { return true }
        guard PageTranslation.base(from) == "en", named || inside.first?.isLowercase == true,
            !inside.contains(where: \.isWhitespace)
        else { return false }
        return NSSpellChecker.shared.checkSpelling(
            of: inside, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        ).length > 0
    }

    /// A text that began with a small letter does so again. German has its nouns in capitals.
    private static func cased(_ parts: [Part], as said: String, _ to: String) -> [Part] {
        let first = said.drop { $0.isWhitespace }.prefix { !$0.isWhitespace }
        guard first.first?.isLetter == true, first == first.lowercased(), PageTranslation.base(to) != "de",
            let at = parts.firstIndex(where: { $0.text.contains(where: \.isLetter) }), !parts[at].fixed
        else { return parts }
        let word = parts[at].text.prefix { !$0.isWhitespace }
        guard word.dropFirst().allSatisfy({ !$0.isUppercase }) else { return parts }   // "PDF", "iPhone"
        var parts = parts
        parts[at].text = word.lowercased() + parts[at].text.dropFirst(word.count)
        return parts
    }

    /// The parts with the spaces around them that `whole` has.
    private static func spaced(_ parts: [Part], as whole: String) -> [Part] {
        var parts = parts
        let lead = String(whole.prefix { $0.isWhitespace })
        let tail = lead.count == whole.count ? "" : String(whole.reversed().prefix { $0.isWhitespace })
        if let first = parts.first, !first.fixed { parts[0].text = String(first.text.drop { $0.isWhitespace }) }
        if let last = parts.last, !last.fixed {
            while parts[parts.count - 1].text.last?.isWhitespace == true { parts[parts.count - 1].text.removeLast() }
        }
        return ([Part(text: lead)] + parts + [Part(text: tail)]).filter { $0.held || !$0.text.isEmpty }
    }

    // MARK: sentences

    /// Cuts a text into sentences, across its parts: a whole text loses links. What stands between the entries of a
    /// list, and a footnote's number after a full stop, are by themselves. Two links with no space between are two
    /// entries.
    static func sentences(_ parts: [Part], in language: String) -> [[Part]] {
        var runs: [[Part]] = [[]], alone = false
        for part in parts {
            let before = runs.last?.last?.text.last { !$0.isWhitespace && !")]»”\"'".contains($0) }
            let wasAlone = alone
            alone =
                part.fixed
                ? !part.text.contains(where: \.isLetter) && (wasAlone || before.map { ".!?…。！？".contains($0) } == true)
                : !part.held && !part.text.contains { $0.isLetter || $0.isNumber }
                    && part.text.contains { "|·•›»/→".contains($0) }
            let touches =
                part.held && !part.fixed && runs.last?.last?.held == true && runs.last?.last?.fixed == false
                && part.text.first?.isLetter == true && runs.last?.last?.text.last?.isLetter == true
            if alone || wasAlone || touches { runs.append([]) }
            runs[runs.count - 1].append(part)
        }
        return runs.flatMap { cut($0, language) }
    }

    private static func cut(_ parts: [Part], _ language: String) -> [[Part]] {
        let all = parts.map(\.text).joined(), tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = all
        tokenizer.setLanguage(NLLanguage(PageTranslation.base(language)))   // it knows its "e.g." and "лат."
        var ends = tokenizer.tokens(for: all.startIndex..<all.endIndex).map {
            all.distance(from: all.startIndex, to: $0.upperBound)
        }
        // A sentence never ends amid a link: its halves would be two.
        var at = 0
        for part in parts {
            let inside = (at + 1)..<max(at + 1, at + part.text.count)
            if part.held { ends.removeAll { inside.contains($0) } }
            at += part.text.count
        }
        if ends.last != all.count { ends = ends.dropLast() + [all.count] }
        var found: [[Part]] = [[]]
        at = 0
        for part in parts {
            var rest = Substring(part.text)
            while !rest.isEmpty {
                let piece = rest.prefix((ends.first ?? all.count) - at)
                var some = part
                some.text = String(piece)
                found[found.count - 1].append(some)
                rest = rest.dropFirst(piece.count)
                at += piece.count
                if at == ends.first, at < all.count {
                    ends.removeFirst()
                    found.append([])
                }
            }
        }
        return found.filter { !$0.isEmpty }
    }
}
