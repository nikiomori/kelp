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
    /// The language the tab's pages were translated from last.
    @ObservationIgnored private var last: String?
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
    /// Whether the page is in another language than it would be translated into, one the user reads too: a page in
    /// Russian may be for someone who doesn't.
    var offers: Bool {
        guard engine != nil, let language else { return false }
        return Self.base(language) != Self.base(target)
    }
    var name: String {
        on ? String(localized: "Show Original") : String(localized: "Translate into \(Self.name(target))")
    }

    private func showButton() {
        button.isHidden = !offers
        button.isOn = on
        button.toolTip = name
        button.setAccessibilityLabel(name)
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
        let goesOn = on && language.map { Self.goesOn(to: $0, after: last) } == true
        if offers, goesOn || language.map({ always.contains(Self.base($0)) }) == true {
            await begin()
        } else {
            on = false
        }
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
        (on, last) = (true, language)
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
            guard let id = item["id"] as? Int, let parts = item["parts"] as? [[String: Any]] else { return nil }
            return .init(
                id: id,
                parts: parts.enumerated().map { index, part in
                    .init(
                        index: index, text: part["text"] as? String ?? "", held: part["held"] as? Bool ?? false,
                        fixed: part["fixed"] as? Bool ?? false, named: part["named"] as? Bool ?? false)
                })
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
                    let parts: [[Any]] = done.parts.map { [$0.index, $0.text] }
                    Task { _ = await self.tell("kelpWords?.put(id, parts)", ["id": done.id, "parts": parts]) }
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

    /// Whether a tab that shows its pages translated does so with the next one: not with one in another language the
    /// user reads.
    nonisolated static func goesOn(
        to language: String, after last: String?, _ mine: [String] = Locale.preferredLanguages
    ) -> Bool {
        last.map(base) == base(language) || !mine.map(base).contains(base(language))
    }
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
