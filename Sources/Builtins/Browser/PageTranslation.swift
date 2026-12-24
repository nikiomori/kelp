// A page in another language, translated in place by macOS on this Mac: nothing of it is sent anywhere.
import AppKit
import Core
import DesignKit
import KelpKit
import NaturalLanguage
import SwiftUI
import Translation
import WebKit
import os

extension SettingKeys {
    /// The language pages are translated into; "auto" is the Mac's own.
    static let translateInto = Setting("browser.translateInto", "auto")
    /// The languages whose pages are translated as they open.
    static let translateAlways = Setting("browser.translateAlways", [String]())
}

/// What translates. Tests have one of their own.
struct TranslationEngine: Sendable {
    /// `slow`: it can, and the Mac could download models that are quicker.
    enum State: Sendable { case ready, slow, toDownload, unknown }
    /// A sentence or more, in the pieces its links and bold words cut it into.
    struct Words: Sendable, Equatable {
        let id: Int, parts: [String]
    }
    var state: @Sendable (_ from: String, _ to: String) async -> State
    /// Tells each translation as it comes, with as many parts as its words had.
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
                    var parts = Array(repeating: "", count: one.parts.count)
                    for sentence in Self.sentences(one.parts) {
                        for (index, text) in try await Self.translate(sentence, session) { parts[index] += text }
                    }
                    await each(Words(id: one.id, parts: parts))
                }
            })
    }

    /// The quick models if the Mac has them, else the careful ones.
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

    /// A sentence's parts, each with its place among those of its words.
    typealias Sentence = [(index: Int, text: String)]

    @available(macOS 26.4, *)
    private static func translate(_ sentence: Sentence, _ session: TranslationSession) async throws -> Sentence {
        guard sentence.contains(where: { $0.text.contains(where: \.isLetter) }) else { return sentence }
        let done = try await session.translate(join(sentence))
        if let whole = split(done.attributedTargetText ?? AttributedString(done.targetText), as: sentence) {
            return whole
        }
        // A link got lost: part by part it reads worse, but every link is there.
        var parts = Sentence()
        for part in sentence {
            let isWords = part.text.contains(where: \.isLetter)
            parts.append((part.index, isWords ? try await session.translate(part.text).targetText : part.text))
        }
        return spaced(parts, as: sentence)
    }

    /// The parts with the spaces around them that the page's own had.
    private static func spaced(_ parts: Sentence, as sentence: Sentence) -> Sentence {
        zip(parts, sentence).map { part, was in
            let words = part.text.trimmingCharacters(in: .whitespaces)
            guard !words.isEmpty else { return (part.index, was.text.contains(where: \.isLetter) ? "" : was.text) }
            let lead = was.text.prefix { $0.isWhitespace }, tail = was.text.reversed().prefix { $0.isWhitespace }
            return (part.index, lead + words + tail)
        }
    }

    /// Cuts words into sentences, across their parts: in a long text the translation loses its links.
    static func sentences(_ parts: [String]) -> [Sentence] {
        let all = parts.joined(), tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = all
        var ends = tokenizer.tokens(for: all.startIndex..<all.endIndex).map {
            all.distance(from: all.startIndex, to: $0.upperBound)
        }
        if ends.last != all.count { ends = ends.dropLast() + [all.count] }
        var found = [Sentence()], at = 0
        for (index, part) in parts.enumerated() {
            var rest = Substring(part)
            while !rest.isEmpty {
                let room = (ends.first ?? all.count) - at, piece = rest.prefix(room)
                found[found.count - 1].append((index, String(piece)))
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

    /// The parts as one text, each marked with its number, which the translation keeps on the words it became.
    static func join(_ sentence: Sentence) -> AttributedString {
        sentence.reduce(into: AttributedString()) { all, part in
            var text = AttributedString(part.text)
            text.link = URL(string: "kelp:\(part.index)")
            all += text
        }
    }
    /// The parts again, or nil when one lost its words.
    /// Limit: they stay in the page's order, also when the translation has them in another.
    static func split(_ text: AttributedString, as sentence: Sentence) -> Sentence? {
        guard var last = sentence.first?.index else { return nil }
        var parts: [Int: String] = [:]
        for run in text.runs {
            if let mark = run.link?.absoluteString.split(separator: ":").last, let index = Int(mark) { last = index }
            parts[last, default: ""] += String(text[run.range].characters)
        }
        let whole = sentence.allSatisfy { part in
            !part.text.contains(where: \.isLetter) || parts[part.index]?.contains(where: \.isLetter) == true
        }
        return whole ? spaced(sentence.map { ($0.index, parts[$0.index] ?? "") }, as: sentence) : nil
    }
}

@MainActor @Observable
final class PageTranslation: NSObject, WKScriptMessageHandler {
    static let handler = "kelpWords"
    /// The page's language, once it's read.
    private(set) var language: String?
    /// Whether the tab shows its pages translated: it goes on so to the next page.
    private(set) var on = false
    @ObservationIgnored var engine = TranslationEngine.system
    @ObservationIgnored private weak var tab: BrowserTab?
    let button = IconButton(.symbol("character.bubble"), tip: "", target: nil, action: nil)
    /// What waits to be translated, what came near the screen last at its start.
    @ObservationIgnored private var waiting: [TranslationEngine.Words] = []
    @ObservationIgnored private var working: Task<Void, Never>?
    @ObservationIgnored private var download: NSView?

    override init() {
        super.init()
        button.isHidden = true
    }

    func follow(_ tab: BrowserTab) {
        self.tab = tab
        tab.web.configuration.userContentController.add(
            WeakHandler(self), contentWorld: BrowserTab.world, name: Self.handler)
        button.onClick = { [weak self] in self?.toggle() }
        track(owner: self) { [weak self] in
            Values(self?.offers == true, self?.on == true)
        } changed: { [weak self] _ in
            self?.showButton()
        }
    }

    /// The language to translate into.
    var target: String {
        let chosen = tab?.app.settings[SettingKeys.translateInto] ?? "auto"
        return chosen == "auto" ? Locale.preferredLanguages.first ?? "en" : chosen
    }
    /// Whether the page is in a language the user hasn't on their Mac's list.
    var offers: Bool {
        guard engine != nil, let language else { return false }
        return !([target] + Locale.preferredLanguages).map(Self.base).contains(Self.base(language))
    }
    var name: String {
        on ? String(localized: "Show Original") : String(localized: "Translate into \(Self.name(target))")
    }

    private func showButton() {
        button.isHidden = !offers
        button.isOn = on
        button.toolTip = name
        button.setAccessibilityLabel(name)
        tab?.home?.side.needsLayout = true
    }

    // MARK: the page

    /// Another page is coming: what waited was the last one's.
    func left() {
        (language, waiting) = (nil, [])
        working?.cancel()
        working = nil
    }

    /// The page is there: reads its language, and translates it when its tab or its language is so.
    func arrived() async {
        guard engine != nil, let web = tab?.web else { return }
        let url = web.url
        let read = await tell(
            "return [document.documentElement.lang, (document.body?.innerText ?? '').slice(0, 2000)]")
        guard let said = read as? [String], said.count == 2, web.url == url else { return }
        language = Self.language(said: said[0], text: said[1])
        let always = tab?.app.settings[SettingKeys.translateAlways] ?? []
        if offers, on || language.map({ always.contains(Self.base($0)) }) == true { await begin() } else { on = false }
    }

    func toggle() {
        Task { if on { await stop() } else { await begin(asked: true) } }
    }

    private func stop() async {
        on = false
        waiting = []
        await tell("kelpWords?.stop()")
    }

    /// Whether macOS offered the quick models, once until Kelp starts again.
    private static var offered = false

    private func begin(asked: Bool = false) async {
        guard let engine, let language else { return NSSound.beep() }
        switch await engine.state(language, target) {
        case .ready: break
        case .slow:
            if asked, !Self.offered {
                Self.offered = true
                _ = await downloaded(from: language)   // after a no it goes on with what there is
            }
        case .toDownload:
            guard await downloaded(from: language) else { return on = false }
        case .unknown:
            on = false
            let words = String(localized: "macOS can’t translate \(Self.name(language)) into \(Self.name(target))")
            return Banner.show(words)
        }
        on = true
        await tell(Self.script)
        await tell("kelpWords.start(into)", ["into": target])
    }

    @discardableResult
    private func tell(_ script: String, _ arguments: [String: Any] = [:]) async -> Any? {
        do {
            return try await tab?.web.callAsyncJavaScript(script, arguments: arguments, contentWorld: BrowserTab.world)
        } catch {
            Logger.kelp("browser").debug("translating a page: \(error)")   // the page may be gone meanwhile
            return nil
        }
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard on, let list = message.body as? [[String: Any]] else { return }
        let words = list.compactMap { item -> TranslationEngine.Words? in
            guard let id = item["id"] as? Int, let parts = item["parts"] as? [String] else { return nil }
            return .init(id: id, parts: parts)
        }
        waiting = words + waiting
        if working == nil { working = Task { await work() } }
    }

    /// Translates a little at a time, so what the user scrolls to doesn't wait for what they left.
    private func work() async {
        while let engine, let language, !waiting.isEmpty, !Task.isCancelled {
            let now = Array(waiting.prefix(8))
            waiting.removeFirst(now.count)
            do {
                try await engine.run(now, language, target) { [weak self] done in
                    guard let self, on, !Task.isCancelled else { return }
                    Task { _ = await self.tell("kelpWords?.put(id, parts)", ["id": done.id, "parts": done.parts]) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                Banner.show(
                    String(localized: "Couldn’t translate this page: \(error.localizedDescription)"), style: .error)
                working = nil
                return await stop()
            }
        }
        if !Task.isCancelled { working = nil }
    }

    /// macOS asks to download the two languages in a sheet of its own, which it shows only over a SwiftUI view.
    private func downloaded(from language: String) async -> Bool {
        guard #available(macOS 26.4, *), download == nil, let over = tab?.web.superview else { return false }
        let target = target
        defer {
            download?.removeFromSuperview()
            download = nil
        }
        return await withCheckedContinuation { done in
            let view = NSHostingView(
                rootView: LanguageDownload(from: language, to: target) { done.resume(returning: $0) })
            view.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
            download = view
            over.addSubview(view)
        }
    }

    // MARK: languages

    nonisolated static func base(_ language: String) -> String {
        String(language.lowercased().prefix { $0 != "-" && $0 != "_" })
    }
    static func name(_ language: String) -> String {
        let ours = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return ours.localizedString(forIdentifier: language) ?? language
    }
    /// The language of a page: of its words, or for a page with few, the one it says.
    nonisolated static func language(said: String, text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        if text.count >= 80, let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.6 {
            return best.key.rawValue
        }
        return said.isEmpty ? nil : said
    }
}

@available(macOS 26.4, *)
private struct LanguageDownload: View {
    let from: String, to: String, done: (Bool) -> Void
    @State private var said = false

    var body: some View {
        Color.clear.translationTask(
            .init(
                source: .init(identifier: from), target: .init(identifier: to), preferredStrategy: .lowLatency)
        ) { session in
            nonisolated(unsafe) let session = session   // macOS hands it to this closure alone
            var ready = true
            do { try await session.prepareTranslation() } catch { ready = false }
            if !said { done(ready) }
            said = true
        }
    }
}
