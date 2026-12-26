import Core
import DesignKit
import Foundation
import KelpKit
import NaturalLanguage
import SwiftUI
import Translation

/// A message in another language, shown in its place until its original is asked for. macOS translates it on this Mac;
/// the agent and its file know nothing of it.
struct ChatTranslation: Equatable {
    struct Pair: Equatable, Sendable { var from: Locale.Language, to: Locale.Language }
    /// Translates each line. Its code comes back as it was.
    typealias Translator = @Sendable ([AttributedString], Pair) async throws -> [AttributedString]
    /// This Mac doesn't have the languages yet.
    struct Missing: Error {}

    /// The words it is of. Once the message has others, it shows as it is again.
    let source: String, pair: Pair
    /// nil while it is being made.
    var blocks: [ChatMarkdown.Block]?
    /// It takes long enough to show that.
    var slow = false

    var from: String { Self.name(pair.from) }

    static func name(_ language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? ""
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    // MARK: Languages

    /// What is said in `blocks` outside code: enough of it to tell the language by.
    static func said(_ blocks: [ChatMarkdown.Block]) -> String {
        var words = ""
        for text in blocks.lazy.flatMap(\.texts) where words.count < 400 {
            for run in text.runs where !isCode(run) { words += String(text[run.range].characters) }
            words += "\n"
        }
        return String(words.prefix(400))
    }

    /// From the language `blocks` are in to the first of the Mac's languages that they aren't in.
    static func pair(_ blocks: [ChatMarkdown.Block], _ mine: [String] = Locale.preferredLanguages) -> Pair? {
        guard let from = language(blocks, mine) else { return nil }
        return languages(mine).first { $0.languageCode != from.languageCode }.map { Pair(from: from, to: $0) }
    }

    /// The language `blocks` are in.
    static func language(_ blocks: [ChatMarkdown.Block], _ mine: [String]) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer(), mine = languages(mine)
        recognizer.processString(said(blocks))
        let guesses = recognizer.languageHypotheses(withMaximum: 5).sorted { $0.value > $1.value }.map {
            (language: Locale.Language(identifier: $0.key.rawValue), sure: $0.value > 0.95)
        }
        guard let first = guesses.first else { return nil }
        // A few words of Russian look Bulgarian to it, so in doubt they are in a language of the Mac's.
        let known = guesses.first { guess in mine.contains { $0.languageCode == guess.language.languageCode } }
        return first.sure ? first.language : (known ?? first).language
    }

    /// The language a whole chat is read in: the first of the Mac's that isn't English.
    /// Limit: agents write English unless asked not to; one that doesn't is translated text by text.
    static func reading(_ mine: [String] = Locale.preferredLanguages) -> Locale.Language? {
        languages(mine).first { $0.languageCode != .english }
    }

    /// Whether there is anything to translate. The language is told only when the Mac has a single one, because that
    /// takes milliseconds and every message asks.
    static func offered(_ blocks: [ChatMarkdown.Block], _ mine: [String] = Locale.preferredLanguages) -> Bool {
        guard said(blocks).contains(where: \.isLetter) else { return false }
        return Set(languages(mine).map(\.languageCode)).count > 1 || pair(blocks, mine) != nil
    }

    /// The Mac's languages without their region: macOS names one after where the person lives (en-UA), and its
    /// translator doesn't know such a pair.
    /// Limit: so a Portuguese reader gets the translator's own choice of Brazil or Portugal.
    private static func languages(_ mine: [String]) -> [Locale.Language] {
        mine.map(Locale.Language.init(identifier:)).map {
            Locale.Language(languageCode: $0.languageCode, script: $0.script)
        }
    }

    // MARK: Translating

    /// macOS's own translator. Before 26.4 it can't keep bold and code in place, so there is none.
    static var mac: Translator? {
        guard #available(macOS 26.4, *) else { return nil }
        return { lines, pair in
            let session = TranslationSession(
                installedSource: pair.from, target: pair.to, preferredStrategy: .lowLatency)
            var came: [AttributedString] = []
            do {
                for var line in lines {   // one by one: a batch comes back with no marks, and no sooner
                    for run in line.runs where isCode(run) { line[run.range].translation.skipsTranslation = true }
                    let response = try await session.translate(line)
                    came.append(response.attributedTargetText ?? AttributedString(response.targetText))
                }
                return came
            } catch  where TranslationError.notInstalled ~= error { throw Missing() }
        }
    }

    /// Sentences, each with its translation. Sentence by sentence, so that a text reads the same while it is written
    /// and after.
    typealias Known = [AttributedString: AttributedString]

    /// The sentences of `blocks` that have words, in their order. The last of an `open` text may have more to come.
    static func sentences(_ blocks: [ChatMarkdown.Block], open: Bool = false) -> [AttributedString] {
        let all = blocks.flatMap(\.texts).flatMap(pieces).map(\.words)
        return (open && blocks.last?.texts.isEmpty == false ? Array(all.dropLast()) : all).filter(saysSomething)
    }

    static func learn(
        _ sentences: [AttributedString], _ pair: Pair, by translator: Translator
    ) async throws -> Known {
        let came = try await translator(sentences, pair)
        guard came.count == sentences.count else { throw CocoaError(.coderInvalidValue) }
        return Known(zip(sentences, zip(came, sentences).map { mended($0, as: $1) })) { $1 }
    }

    /// `blocks` in the other language, all else about them as it was, up to the first sentence that isn't `known`.
    static func told(
        _ blocks: [ChatMarkdown.Block], _ known: Known, open: Bool = false
    ) -> [ChatMarkdown.Block] {
        var left = blocks.flatMap(\.texts).flatMap(pieces).count
        if open, blocks.last?.texts.isEmpty == false { left -= 1 }
        return told(blocks, known, &left)
    }

    /// `left` is how many sentences may still show: none after the first that isn't known.
    private static func told(
        _ blocks: [ChatMarkdown.Block], _ known: Known, _ left: inout Int
    ) -> [ChatMarkdown.Block] {
        var shown: [ChatMarkdown.Block] = [], stopped = false
        for block in blocks where !stopped {
            if case .quote(let inside, let note) = block {
                let all = inside.flatMap(\.texts).flatMap(pieces).count, before = left
                let some = told(inside, known, &left)
                stopped = before - left < all
                if !some.isEmpty { shown.append(.quote(some, note)) }
                continue
            }
            var says = block.texts.flatMap(pieces).isEmpty
            let made = block.mapped { text in
                var whole = AttributedString(), gap = AttributedString()
                for piece in pieces(text) where !stopped {
                    let words = saysSomething(piece.words) ? known[piece.words] : piece.words
                    guard left > 0, let words else {
                        stopped = true
                        break
                    }
                    left -= 1
                    says = true
                    whole += gap + words
                    gap = piece.gap
                }
                return stopped ? whole : whole + gap
            }
            if says { shown.append(made) }
        }
        return shown
    }

    /// `text` by sentences, each with the space or the line break after it. Each line goes by itself: the translator
    /// doubles the line breaks inside a text.
    private static func pieces(_ text: AttributedString) -> [(words: AttributedString, gap: AttributedString)] {
        let plain = String(text.characters), tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = plain
        func part(_ from: String.Index, _ to: String.Index) -> AttributedString {
            let start = plain.distance(from: plain.startIndex, to: from)
            let lower = text.index(text.startIndex, offsetByCharacters: start)
            return AttributedString(text[lower..<text.index(lower, offsetByCharacters: plain[from..<to].count)])
        }
        var found: [(words: AttributedString, gap: AttributedString)] = []
        for line in plain.split(separator: "\n", omittingEmptySubsequences: false) {
            let end = line.endIndex == plain.endIndex ? line.endIndex : plain.index(after: line.endIndex)
            let sentences = tokenizer.tokens(for: line.startIndex..<line.endIndex)
            var from = line.startIndex
            for (index, sentence) in sentences.enumerated() {
                let to = index == sentences.count - 1 ? end : min(sentence.upperBound, end)
                let last = plain[from..<to].lastIndex { !$0.isWhitespace }.map { plain.index(after: $0) } ?? from
                found.append((part(from, last), part(last, to)))
                from = to
            }
            if sentences.isEmpty, from < end { found.append((AttributedString(), part(from, end))) }
        }
        return found
    }
    private static func saysSomething(_ line: AttributedString) -> Bool {
        line.runs.contains { !isCode($0) && line[$0.range].characters.contains(where: \.isLetter) }
    }
    private static func isCode(_ run: AttributedString.Runs.Run) -> Bool {
        run.inlinePresentationIntent?.contains(.code) == true
    }

    /// `came` with its marks where they belong. The translator leaves code as it was, but its marks can be a few
    /// letters off: code is found again by its text, and other marks go to whole words. With a piece of code lost, the
    /// line stays as it was.
    static func mended(_ came: AttributedString, as line: AttributedString) -> AttributedString {
        let letters = Array(came.characters)
        var marks = [AttributeContainer?](repeating: nil, count: letters.count)
        var code = [Bool](repeating: false, count: letters.count)
        // The longest first, or `code` would take the end of `more code`.
        let pieces = line.runs.filter(isCode).map { (Array(line[$0.range].characters), $0.attributes) }
            .sorted { $0.0.count > $1.0.count }
        func isWord(_ index: Int) -> Bool {
            letters.indices.contains(index) && !code[index] && (letters[index].isLetter || letters[index].isNumber)
        }
        for (piece, attributes) in pieces {
            let places = letters.indices.lazy.map { $0..<($0 + piece.count) }
            guard
                let place = places.first(where: {
                    $0.upperBound <= letters.count && letters[$0].elementsEqual(piece) && !code[$0].contains(true)
                        && !(isWord($0.lowerBound) && isWord($0.lowerBound - 1))   // `a` isn't the a of a word
                        && !(isWord($0.upperBound - 1) && isWord($0.upperBound))
                })
            else { return line }
            for index in place { (marks[index], code[index]) = (attributes, true) }
        }
        for run in came.runs where !isCode(run) && (run.link != nil || run.inlinePresentationIntent != nil) {
            var start = came.characters.distance(from: came.startIndex, to: run.range.lowerBound)
            var end = came.characters.distance(from: came.startIndex, to: run.range.upperBound)
            while start < end, letters[start].isWhitespace { start += 1 }
            while end > start, letters[end - 1].isWhitespace { end -= 1 }
            guard start < end else { continue }
            while isWord(start), isWord(start - 1) { start -= 1 }
            while isWord(end - 1), isWord(end) { end += 1 }
            for index in start..<end where !code[index] { marks[index] = run.attributes }
        }
        var whole = AttributedString()
        for index in letters.indices {
            // It puts more spaces beside code than there were, also before the comma or the full stop after it.
            if !code[index], letters[index] == " " {
                let next = letters[index...].firstIndex { $0 != " " } ?? letters.endIndex
                let ends =
                    next == letters.endIndex
                    || ",.;:!?)".contains(letters[next])
                        && (next + 1 == letters.endIndex || letters[next + 1].isWhitespace)
                let afterCode = letters[..<index].lastIndex { $0 != " " }.map { code[$0] } == true
                let first = whole.characters.isEmpty && line.characters.first != " "
                if next > index + 1 || ends && afterCode || first { continue }
            }
            whole += AttributedString(String(letters[index]), attributes: marks[index] ?? AttributeContainer())
        }
        return whole
    }
}

extension ChatModel {
    /// What a message says, as it is laid out. The user's own is shown as typed.
    static func blocks(_ turn: Turn) -> [ChatMarkdown.Block] {
        turn.role == .user
            ? [.text(ChatWords.typed(PromptBand.split(turn.text).words), heading: nil)] : ChatMarkdown.blocks(turn.text)
    }

    /// Whether `turn`, which shows `blocks`, has a translation to show or to take away.
    func canTranslate(
        _ turn: Turn, _ blocks: [ChatMarkdown.Block], _ mine: [String] = Locale.preferredLanguages
    ) -> Bool {
        translation(of: turn) != nil || translator != nil && ChatTranslation.offered(blocks, mine)
    }

    /// The translation a message shows, or that is being made.
    func translation(of turn: Turn) -> ChatTranslation? {
        translations[turn.id].flatMap { $0.source == turn.text ? $0 : nil }
    }

    /// Translates a message, or brings its original back.
    func toggleTranslation(of turn: Turn) {
        guard translation(of: turn) != nil else {
            Task { await translate(turn) }
            return
        }
        translations[turn.id] = nil
        settled[turn.id] = turn.text   // the chat's switch leaves it so
    }

    func translate(_ turn: Turn) async {
        let blocks = Self.blocks(turn)
        guard let translator, let pair = ChatTranslation.pair(blocks) else { return cannotTranslate(turn) }
        translations[turn.id] = ChatTranslation(source: turn.text, pair: pair)
        let left = ChatTranslation.sentences(blocks).filter { known[pair.to]?[$0] == nil }
        let result = await whileSlow(
            { [self] in translations[turn.id]?.slow = true },
            during: { () -> Result<ChatTranslation.Known, Error> in
                do { return .success(try await ChatTranslation.learn(left, pair, by: translator)) } catch {
                    return .failure(error)
                }
            })
        // Its original was asked for meanwhile, or the message has more words.
        guard let now = translations[turn.id], now.source == turn.text, now.blocks == nil else { return }
        switch result {
        case .success(let more):
            known[pair.to, default: [:]].merge(more) { $1 }
            translations[turn.id] = ChatTranslation(
                source: turn.text, pair: pair, blocks: ChatTranslation.told(blocks, known[pair.to] ?? [:]))
        case .failure(is ChatTranslation.Missing): wantsLanguages = WantedLanguages(pair: pair, turn: turn)
        case .failure: cannotTranslate(turn)
        }
    }

    /// `turn` is nil when the whole chat waits for them.
    struct WantedLanguages: Equatable { var pair: ChatTranslation.Pair, turn: Turn? }

    /// macOS asked about the languages: it has them now, or `error` says why not.
    func languagesCame(_ wanted: WantedLanguages, _ error: Error?) async {
        wantsLanguages = nil
        let refused = error is CancellationError || (error as? CocoaError)?.code == .userCancelled
        guard let turn = wanted.turn else {
            if refused { translate(all: false) } else if error == nil { translateAll() } else { stopTranslating() }
            return
        }
        guard error != nil else { return await translate(turn) }
        if refused { translations[turn.id] = nil } else { cannotTranslate(turn) }
    }

    private func cannotTranslate(_ turn: Turn) {
        translations[turn.id] = nil
        Banner.show(
            turn.role == .user
                ? String(localized: "The message couldn’t be translated.")
                : String(localized: "The answer couldn’t be translated."),
            action: (String(localized: "Try Again"), { [weak self] in Task { await self?.translate(turn) } }))
    }
}

/// Under a translated message.
struct ChatTranslationNote: View {
    let translation: ChatTranslation, original: () -> Void
    var body: some View {
        HStack(spacing: Metrics.gapWide) {
            Text("Translated from \(translation.from)").foregroundStyle(.secondary)
            Button(String(localized: "Show Original"), action: original).fontWeight(.medium)
                .buttonStyle(PointerButtonStyle(flush: true))
        }
        .font(.ui(TextSize.row))
    }
}

/// Has macOS ask to download the languages a translation needs, in its own window.
struct ChatLanguages: View {
    let model: ChatModel
    var body: some View {
        if #available(macOS 26.4, *), let wanted = model.wantsLanguages {
            Color.clear.translationTask(
                .init(source: wanted.pair.from, target: wanted.pair.to, preferredStrategy: .lowLatency)
            ) { @Sendable [model] session in   // off the main actor, where the session works
                do {
                    try await session.prepareTranslation()
                    await model.languagesCame(wanted, nil)
                } catch { await model.languagesCame(wanted, error) }
            }
        }
    }
}
