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
                    for sentence in Self.sentences(one.parts) {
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
        if came == nil {   // a link got lost: what it says by itself is somewhere in there
            var alone: [Int: String] = [:]
            let marked = Set(text.runs.compactMap { number($0.link) })
            for part in sentence where part.held && part.hasWords && !marked.contains(part.index) {
                let said = AttributedString(part.text.trimmingCharacters(in: .whitespacesAndNewlines))
                alone[part.index] = String(try await model(said).characters)
            }
            came = split(text, as: sentence, alone: alone)
        }
        if came == nil {   // or with all else marked too, what stands where it was is known
            came = split(try await model(join(sentence, all: true)), as: sentence, all: true)
        }
        if came == nil {   // part by part it reads worse, but every link is there
            var parts: [Part] = []
            for part in sentence {
                let text = part.hasWords ? String(try await model(AttributedString(part.text)).characters) : part.text
                parts += spaced(cased([place(part, text)], as: part.text, to), as: part.text)
            }
            came = parts
        }
        return spaced(cased(came ?? [], as: said, to), as: whole)
    }

    private static func place(_ part: Part, _ text: String) -> Part {
        Part(index: part.held ? part.index : Part.plain, text: text, held: part.held, fixed: part.fixed)
    }
    private static func asItWas(_ sentence: [Part]) -> [Part] { sentence.map { place($0, $0.text) } }

    /// Whether a text is in the language already, as a quote or a comment may be.
    static func isIn(_ language: String, _ text: String, _ from: String) -> Bool {
        guard text.count >= 20 else { return false }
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

    // MARK: its links

    /// The parts as one text, its links marked with their number, which the translation keeps on the words they became.
    static func join(_ sentence: [Part], all: Bool = false) -> AttributedString {
        sentence.reduce(into: AttributedString()) { whole, part in
            var text = AttributedString(part.text)
            if all || part.held { text.link = URL(string: "kelp:\(part.index)") }
            whole += text
        }
    }

    private static func number(_ link: URL?) -> Int? {
        link?.absoluteString.split(separator: ":").last.flatMap { Int($0) }
    }

    /// The parts in the translation's order, or nil when one that is held isn't found. `alone`: what those that have no
    /// mark say by themselves. `all`: each part was marked.
    static func split(
        _ text: AttributedString, as sentence: [Part], alone: [Int: String] = [:], all: Bool = false
    ) -> [Part]? {
        let letters = Array(text.characters)
        var marks: [Int: [Range<Int>]] = [:], at = 0
        for run in text.runs {
            let end = at + text.characters[run.range].count
            if let index = number(run.link) { marks[index, default: []].append(at..<end) }
            at = end
        }
        var owner = [Int?](repeating: nil, count: letters.count)
        let held = sentence.filter(\.held)
        for part in held.filter(\.fixed) + held.filter({ !$0.fixed }) {   // what stays as it is can be found for sure
            let marked = whole(marks[part.index] ?? [])
            let place =
                part.fixed
                ? find(
                    Array(part.text), in: letters, near: marked?.lowerBound ?? expected(part, sentence, letters), owner)
                    ?? marked.map { mark in
                        let from = mark.first { !letters[$0].isWhitespace } ?? mark.lowerBound
                        return from..<max(from + 1, (mark.last { !letters[$0].isWhitespace } ?? from) + 1)
                    }
                : marked.map { words($0, letters, part.text) }
                    ?? alone[part.index].flatMap { like($0, in: letters, owner) }
                    ?? (all ? lost(part, sentence, marks, letters) : nil)
            // Another in its midst leaves it the larger half.
            let free = (place ?? 0..<0).split { owner[$0] != nil }.max { $0.count < $1.count }
            guard let free, !free.isEmpty else { return nil }
            for index in free { owner[index] = part.index }
        }
        return pieces(letters, owner, held)
    }

    private static func pieces(_ letters: [Character], _ owner: [Int?], _ held: [Part]) -> [Part]? {
        var parts: [Part] = [], told = Set<Int>(), at = 0
        while at < letters.count {
            let end = owner[at...].firstIndex { $0 != owner[at] } ?? letters.count, text = String(letters[at..<end])
            if let part = held.first(where: { $0.index == owner[at] }) {
                guard told.insert(part.index).inserted else { return nil }
                parts.append(place(part, part.fixed ? part.text : text))
            } else {
                parts.append(Part(text: text))
            }
            at = end
        }
        return parts
    }

    /// A link's marks as one. Words that came between them are the link's too, unless they are more than it.
    private static func whole(_ marks: [Range<Int>]) -> Range<Int>? {
        guard let first = marks.first, let last = marks.last else { return nil }
        let all = first.lowerBound..<last.upperBound, marked = marks.reduce(0) { $0 + $1.count }
        return all.count <= marked * 2 ? all : marks.max { $0.count < $1.count }
    }

    /// The mark over whole words: it can be some letters off, or have the space and the full stop after them.
    private static func words(_ mark: Range<Int>, _ letters: [Character], _ was: String) -> Range<Int> {
        func isWord(_ index: Int) -> Bool {
            letters.indices.contains(index) && (letters[index].isLetter || letters[index].isNumber)
        }
        let said = was.trimmingCharacters(in: .whitespacesAndNewlines)
        func isEdge(_ index: Int, _ edge: Character?) -> Bool {
            !isWord(index) && letters[index] != edge
        }
        var start = mark.lowerBound, end = mark.upperBound
        while start < end, isEdge(start, said.first) { start += 1 }
        while end > start, isEdge(end - 1, said.last) { end -= 1 }
        guard start < end else { return mark }
        while isWord(start), isWord(start - 1) { start -= 1 }
        while isWord(end - 1), isWord(end) { end += 1 }
        return start..<end
    }

    /// About where a part is, if the translation goes as the page does.
    private static func expected(_ part: Part, _ sentence: [Part], _ letters: [Character]) -> Int {
        let before = sentence.prefix { $0.index != part.index }.reduce(0) { $0 + $1.text.count }
        return before * letters.count / max(1, sentence.reduce(0) { $0 + $1.text.count })
    }

    /// Where a text is, the nearest to `mark` of its places.
    private static func find(
        _ text: [Character], in letters: [Character], near mark: Int, _ owner: [Int?]
    ) -> Range<Int>? {
        guard !text.isEmpty, text.count <= letters.count else { return nil }
        return (0...(letters.count - text.count)).filter {
            letters[$0..<($0 + text.count)].elementsEqual(text)
                && owner[$0..<($0 + text.count)].allSatisfy { $0 == nil }
        }.min { abs($0 - mark) < abs($1 - mark) }.map { $0..<($0 + text.count) }
    }

    /// Where the words of `said` are, which may have other endings there.
    private static func like(_ said: String, in letters: [Character], _ owner: [Int?]) -> Range<Int>? {
        func isWord(_ letter: Character) -> Bool { letter.isLetter || letter.isNumber }
        let sought = said.lowercased().split { !isWord($0) }.map(Array.init)
        let there = letters.indices.split { !isWord(letters[$0]) }
        guard !sought.isEmpty, sought.count <= there.count else { return nil }
        for at in 0...(there.count - sought.count) {
            let some = there[at..<(at + sought.count)]
            let fits = zip(some, sought).allSatisfy { place, word in
                let same = zip(letters[place.startIndex..<place.endIndex], word).prefix {
                    $0.lowercased() == String($1)
                }
                return Double(same.count) >= 0.7 * Double(max(place.count, word.count))
            }
            if fits, let first = some.first, let last = some.last,
                owner[first.startIndex..<last.endIndex].allSatisfy({ $0 == nil })
            {
                return first.startIndex..<last.endIndex
            }
        }
        return nil
    }

    /// A link that has no mark: as many words as it had, at the end of the part before it.
    private static func lost(
        _ part: Part, _ sentence: [Part], _ marks: [Int: [Range<Int>]], _ letters: [Character]
    ) -> Range<Int>? {
        guard let at = sentence.firstIndex(where: { $0.index == part.index }), at > 0, !sentence[at - 1].held,
            let before = whole(marks[sentence[at - 1].index] ?? []).map({ words($0, letters, "a") })
        else { return nil }
        var start = before.upperBound, left = part.text.split(separator: " ").count
        while start > before.lowerBound {
            if letters[start - 1].isWhitespace {
                left -= 1
                if left == 0 { break }
            }
            start -= 1
        }
        return start > before.lowerBound ? start..<before.upperBound : nil
    }

    // MARK: sentences

    /// Cuts a text into sentences, across its parts: a whole text loses links. What stands between the entries of a
    /// list, and a footnote's number after a full stop, are by themselves. Two links with no space between are two
    /// entries.
    static func sentences(_ parts: [Part]) -> [[Part]] {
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
        return runs.flatMap(cut)
    }

    private static func cut(_ parts: [Part]) -> [[Part]] {
        let all = parts.map(\.text).joined(), tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = all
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
