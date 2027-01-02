import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

@MainActor private func browser() throws -> (AppModel, MainWindowController, BrowserPlace) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
    app.worktrees = [Worktree(id: "a", repoId: "r1", branch: "a", path: "/tmp/atlas/a")]
    app.workbench.show(workspace: "a")
    let place = try app.workbench.openBrowser()
    place.restore()
    return (app, main, place)
}

private typealias Part = TranslationEngine.Part

extension TranslationEngine.Words {
    /// Its parts in the order they have, each with other words: what an engine of a test tells.
    func told(_ change: (String) -> String) -> Self {
        .init(
            id: id,
            parts: parts.map { part in
                var part = part
                if !part.held { part.index = Part.plain }
                if !part.fixed { part.text = change(part.text) }
                return part
            })
    }
}

/// "Run [go] in {make}": a link in square brackets, code in braces.
private func parts(_ text: String) -> [Part] {
    var found: [Part] = []
    for letter in text {
        switch letter {
        case "[", "{": found.append(Part(index: found.count, text: "", held: true, fixed: letter == "{"))
        case "]", "}": found.append(Part(index: found.count, text: ""))
        default:
            if found.isEmpty { found.append(Part(index: 0, text: "")) }
            found[found.count - 1].text.append(letter)
        }
    }
    let said = found.filter { !$0.text.isEmpty }
    return said.enumerated().map { Part(index: $0, text: $1.text, held: $1.held, fixed: $1.fixed) }
}
private func written(_ parts: [Part]) -> String {
    parts.map { $0.fixed ? "{\($0.text)}" : $0.held ? "[\($0.text)]" : $0.text }.joined()
}
/// "Вчера <1:книгу >": what has a link's mark.
private func marked(_ text: String) -> AttributedString {
    var whole = AttributedString()
    for (at, piece) in text.components(separatedBy: CharacterSet(charactersIn: "<>")).enumerated() {
        let isMarked = at % 2 == 1
        var words = AttributedString(isMarked ? String(piece.dropFirst(2)) : piece)
        if isMarked { words.link = URL(string: "kelp:\(piece.prefix(1))") }
        whole += words
    }
    return whole
}

private struct Told: Sendable {
    let page: String, model: [String], shown: String
    init(_ page: String, _ model: [String], _ shown: String) {
        (self.page, self.model, self.shown) = (page, model, shown)
    }
}

/// What macOS's translator gives back, word for word, and what the page shows of it.
@Test(arguments: [
    // The words around a link go where the other language has them.
    Told("I read [the book] yesterday.", ["Вчера я прочитал <1:книгу>."], "Вчера я прочитал [книгу]."),
    Told("The [cache] of [the page]", ["<3:Страницы ><1:кэш>"], "[Страницы] [кэш]"),
    // A mark some letters off, and one with the space and the full stop.
    Told("See [the report] now.", ["Смотрите от<1:чет >сейчас."], "Смотрите [отчет] сейчас."),
    Told("About 30 [genera].", ["Около 30 <1:родов.>"], "Около 30 [родов]."),
    // Code is found by what it is, and stays so.
    Told("Run {go run} now.", ["Сейчас запустите go run."], "Сейчас запустите {go run}."),
    Told("Set {Array} here.", ["Здесь задайте <1:массив >."], "Здесь задайте {Array} ."),
    // A link without a mark: by its own words, by what stands before it, and part by part.
    Told("Like a [xylem] and", ["Как ксилеме и", "Ксилема"], "Как [ксилеме] и"),
    Told(
        "Roots (called [holdfast]) hold.",
        ["Корни (называемые удержанием) крепят.", "Держаться", "<0:Корни (называемые удержанием><2:) крепят.>"],
        "Корни (называемые [удержанием]) крепят."
    ),
    // None has a mark, as happens from Russian: most of its words, and the words nearest to where it was.
    Told(
        "[Ламинария японская] растёт у [берегов].",
        [
            "Japanese kelp grows along the coast.", "Japanese laminaria", "Shores",
            "Japanese kelp grows along the coast."
        ],
        "[Japanese kelp] grows along the [coast]."
    ),
    // Code that is gone.
    Told("so {it} goes", ["вот", "вот", "Так", "Идет"], "так {it} идет"),
    Told(" and more ", ["И еще"], " и еще "), Told("PDF and more", ["pdf и еще"], "pdf и еще")
])
private func aSentenceKeepsItsLinksAndCode(_ told: Told) async throws {
    let page = told.page, shown = told.shown
    var left = told.model
    let (from, to) = page.contains(/[а-я]/) ? ("ru", "en") : ("en", "ru")
    let told = try await TranslationEngine.translate(parts(page), from, to) { _ in marked(left.removeFirst()) }
    #expect(written(told) == shown)
    #expect(left.isEmpty)
    #expect(Set(told.filter(\.held).map(\.index)) == Set(parts(page).filter(\.held).map(\.index)))
}

/// A word by itself isn't a dictionary's entry, a name isn't a word, and what is in the language stays.
@Test(arguments: [
    ("Reset", "Сброс", ["Reset."]), ("reset", "сброс", ["Reset."]), ("Close", "Закрыть", []), ("HOME", "ГЛАВНАЯ", []),
    ("log in", "войти", []), ("ghostty-org", "ghostty-org", []), ("v1.2", "v1.2", []), ("useEffect", "useEffect", []),
    ("Отличная статья, спасибо автору.", "Отличная статья, спасибо автору.", []), ("| 12", "| 12", [])
])
func aWordAloneIsAButtons(page: String, shown: String, asked: [String]) async throws {
    var heard: [String] = []
    let told = try await TranslationEngine.translate(parts(page), "en", "ru") {
        heard.append(String($0.characters))
        return AttributedString("Сброс.")
    }
    #expect(written(told) == shown && heard == asked)
}

/// A Russian sentence with names in Latin letters isn't English yet.
@Test(arguments: [
    ("The harbour is quiet at this hour.", "en", "ru", true), ("Гавань в этот час тиха и пуста.", "en", "ru", false),
    ("латинское: Oceanus Sarmaticus (Сарматский океан), Sarmaticum mare", "en", "ru", false),
    ("Port jest o tej porze cichy i pusty.", "en", "pl", false), ("Hi there", "en", "ru", false)
])
func whatIsInTheLanguageAlreadyIsTold(text: String, to: String, from: String, already: Bool) {
    #expect(TranslationEngine.isIn(to, text, from) == already)
}

@Test(arguments: [("Все", "ru", "All"), ("Главная", "ru", "Home"), ("Dalej", "pl", "Next"), ("Close", "en", nil)])
func aButtonHasItsEnglishWord(word: String, from: String, shown: String?) {
    #expect(PageLabels.label(word, from, "en-US") == shown)
}

/// A person's name in a link to them stays; the same word in another link is a word.
@Test(arguments: [(true, "by turtleyacht"), (false, "by яхта")])
func aLinkToAPersonKeepsTheName(named: Bool, shown: String) async throws {
    var page = parts("by [turtleyacht]")
    page[1].named = named
    let told = try await TranslationEngine.translate(page, "en", "ru") { _ in
        marked(named ? "by <1:turtleyacht>" : "by <1:яхта>")
    }
    #expect(told.map(\.text).joined() == shown)
}

@Test(arguments: [
    ("One here. Two [with a link] there. Three.", ["One here. ", "Two [with a link] there. ", "Three."]),
    ("Home", ["Home"]), (" ", [" "]),
    ("[new] | [past] | [ask]", ["[new]", " | ", "[past]", " | ", "[ask]"]),   // a list's entries
    ("Kelp grows.{[3]} It is big.", ["Kelp grows.", "{[3]}", " It is big."]),   // a footnote
    ("Kelp{[3]} grows.", ["Kelp{[3]} grows."]), ("[Sign in][Help]", ["[Sign in]", "[Help]"]),
    ("See [Dr. No. It is old] now.", ["See [Dr. No. It is old] now."])
])
func aTextIsTranslatedByItsSentences(page: String, cut: [String]) {
    let found = TranslationEngine.sentences(page.contains("{[") ? footnoted(page) : parts(page), in: "en")
    #expect(found.map(written) == cut)
}
private func footnoted(_ page: String) -> [Part] {
    let cut = page.components(separatedBy: "{[3]}")
    return [
        Part(index: 0, text: cut[0]), Part(index: 1, text: "[3]", held: true, fixed: true), Part(index: 2, text: cut[1])
    ]
}

@Test(arguments: [
    ("en", "Киты дышат воздухом и часто поднимаются на поверхность воды, чтобы сделать вдох, а потом ныряют.", "ru"),
    ("de", "Hallo", "de"), ("", "Hi", nil)
])
func aPagesLanguageIsThatOfItsWords(said: String, text: String, language: String?) {
    #expect(PageTranslation.language(said: said, text: text) == language)
}

/// A tab goes on translating, but not into what the user would rather read as it is.
@Test(arguments: [("pl", "pl", true), ("de", "pl", true), ("ru", "pl", false), ("ru-RU", "ru", true)])
func aTabGoesOnTranslating(language: String, last: String, goesOn: Bool) {
    #expect(PageTranslation.goesOn(to: language, after: last, ["en-US", "ru-US"]) == goesOn)
}

@MainActor @Test func aPageIsTranslatedInItsPlaceAndBack() async throws {
    let (app, main, place) = try browser()
    let tab = try #require(place.frontPage), translation = tab.translation
    main.window?.setContentSize(NSSize(width: 1200, height: 800))   // what is on screen comes first
    app.settings.set(SettingKeys.translateInto, "en")
    // Capitals stand for the other language.
    translation.engine = TranslationEngine(state: { _, _ in .ready }) { words, _, _, each in
        for one in words { await each(one.told { $0.uppercased() }) }
    }
    let text = "Les baleines sont des mammifères marins qui respirent de l’air et remontent souvent à la surface."
    let page = """
        <html lang=fr><body><p id=a>\(text) <a href=/x>un lien</a> ici</p><pre id=c>du code</pre>
        <div style="height:9000px"></div><p id=far>plus loin</p></body></html>
        """
    tab.web.loadHTMLString(page, baseURL: URL(string: "https://a.example"))
    func read(_ id: String) async throws -> String {
        try await tab.web.evaluateJavaScript("document.getElementById('\(id)')?.innerHTML ?? ''") as? String ?? ""
    }
    #expect(try await waitFor(40) { translation.language == "fr" })   // WebKit starts a page in 10–30 s on a busy Mac
    #expect(translation.offers)   // also on a Mac that speaks French
    translation.toggle()
    #expect(try await waitFor { try await read("a").hasSuffix("SURFACE. <a href=\"/x\">UN LIEN</a> ICI") })
    #expect(try await read("c") == "du code")
    #expect(try await read("far") == "plus loin")   // far below the screen it waits
    _ = try await tab.web.evaluateJavaScript("a.insertAdjacentHTML('afterend', '<p id=b>encore un mot</p>'); 0")
    #expect(try await waitFor { try await read("b") == "ENCORE UN MOT" })
    translation.toggle()
    #expect(try await waitFor { try await read("b") == "encore un mot" })
    #expect(try await read("a").hasPrefix("Les baleines"))
    #expect(!translation.on)
    main.window?.orderOut(nil)
}

/// Links change places with the words around them, code stays, and all of it comes back as it was.
@MainActor @Test(.timeLimit(minutes: 1)) func aTranslationHasItsOwnOrder() async throws {
    let (app, main, place) = try browser()
    defer { main.window?.orderOut(nil) }
    let tab = try #require(place.frontPage), translation = tab.translation
    main.window?.setContentSize(NSSize(width: 1200, height: 800))
    app.settings.set(SettingKeys.translateInto, "en")
    translation.engine = TranslationEngine(state: { _, _ in .ready }) { words, _, _, each in
        for one in words {
            let told = one.told { $0.uppercased() }
            await each(.init(id: one.id, parts: told.parts.reversed()))
        }
    }
    let was =
        "un <a href=\"/x\">deux</a> trois <code>quatre()</code> cinq <b>six</b><s> </s><i class=\"n\">[<u>7</u>]</i> huit"
    let text = "Les baleines sont des mammifères marins qui respirent de l’air et remontent souvent à la surface."
    tab.web.loadHTMLString(
        "<html lang=fr><body><p>\(text)</p><p id=a>\(was)</p></body></html>", baseURL: URL(string: "https://a.example"))
    func read() async throws -> String {
        try await tab.web.evaluateJavaScript("document.getElementById('a')?.innerHTML ?? ''") as? String ?? ""
    }
    #expect(try await waitFor(40) { translation.language == "fr" })
    #expect(translation.offers)
    translation.toggle()
    let shown =
        " HUIT<i class=\"n\">[<u>7</u>]</i> <b>SIX</b> CINQ <code>quatre()</code> TROIS <s></s><a href=\"/x\">DEUX</a>UN "
    #expect(try await waitFor { try await read() == shown })
    translation.toggle()
    #expect(try await waitFor { try await read() == was })
}
