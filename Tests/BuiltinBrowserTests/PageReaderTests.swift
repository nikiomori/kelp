import AppKit
import Core
import DesignKit
import Network
import PDFKit
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// The reading view: which pages have an article, what of it is shown, and that the page is as it was after it.

private let words = "The harbour is quiet at this hour, and the water slaps the ladder while a halyard keeps time. "
private func p(_ times: Int = 2) -> String { "<p>\(String(repeating: words, count: times))</p>" }
private let article = """
    <title>Low water - The Tide Table</title><meta name="author" content="Mara Lind">
    <style>.gone { display: none }</style>
    <nav><a href="/">Home</a> <a href="/news">News</a></nav>
    <form><article id="story" class="post has-sidebar">
      <h1>Low water<a href="#story">¶</a></h1>
      <p>The first words of all.</p>
      <div class="share-buttons"><p>Share this with everyone you know, as often as you like, on every network.</p></div>
      \(p(4))<p>See the <a href="/chart" onclick="window.pressed = 1">chart</a><sup><a href="#n1">1</a></sup></p>
      <figure><div><img src="/pier.png" alt="The pier"></div><figcaption>The pier at noon</figcaption></figure>
      <div>Words of a line <b>of their own</b><div>\(words)</div></div>
      <p class="gone">Not for the eyes</p><script>window.runs = (window.runs ?? 0) + 1</script>
      <h2 id="social-share"><a href="#social-share">At the ladder</a></h2>
      <h1>A second part</h1><aside class="note">Mind the step</aside><aside>Win a boat</aside>
      <p>It is <span style="position:absolute;display:block"><math><mi>n</mi></math></span> old
        and weighs <span class="mwe-math-element"><span style="display:none"><math><mi>m</mi></math></span><img
        aria-hidden="true" src="/m.svg"></span> here</p>
      <img data-src="/late.png" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" alt="late">
      <img data-src="http://[" alt="broken"><button><img src="/large.png" alt="large"> Enlarge</button>
      <iframe src="https://evil.example/?youtube.com/embed"></iframe>
      <pre><span style="display:block">one</span><span style="display:block">two</span></pre>
      \(p(4))<ul><li id="n1">A note</li></ul>
    </article></form>
    <section class="comments"><p>\(String(repeating: "First! ", count: 300))</p><p>\(words)\(words)</p></section>
    <div style="height:3000px"></div>
    """

private let long = words + words, line = "<div>\(long)</div>"
private let links = String(repeating: "<div><a href='/story'>\(words)</a></div>", count: 12)
private let story = "<div><h2><a href='/story'>A story</a></h2>\(p(1))</div>"
private let harbour = String(repeating: "この時間の港は静かだ。", count: 9)
private let pages: [(name: String, html: String, has: Bool)] = [
    ("an article", article, true),
    ("words in lines of their own", "<main>\(line)\(line)\(line)\(line)</main>", true),
    ("Japanese", String(repeating: "<p>\(harbour)</p>", count: 3), true),
    ("one cell with broken lines", "<table><td>\(String(repeating: long + "<br><br>", count: 9))</table>", true),
    ("a few words", "<h1>Sign in</h1>\(p(1))", false),
    ("a front page", String(repeating: story, count: 8), false),
    ("a front page of links", "<main>\(p(4))\(p(4))\(links)</main>", false),
    ("a feed", String(repeating: "<article>\(p(2))</article>", count: 6), false),
    ("menus only", "<nav>\(p(9))\(p(9))</nav><aside>\(p(9))</aside>", false)
]

@MainActor private struct ReadRig {
    let ask: AskRig
    var tab: BrowserTab { ask.tab }
    var reader: PageReader { tab.reader }

    init(_ html: String) async throws {
        ask = try AskRig()
        try await load(html)
    }
    func load(_ html: String) async throws {
        let title = "t\(UUID().uuidString.prefix(6))"
        tab.web.loadHTMLString(
            "<!doctype html><html><body>\(html)<i id='\(title)'></i>",
            baseURL: URL(string: "https://\(title.lowercased()).example/story"))
        #expect(
            try await waitFor(40) {
                tab.web.url?.host == "\(title.lowercased()).example" && !tab.web.isLoading
            })
    }
    /// In Kelp's own world, where the view is.
    func js(_ script: String) async throws -> String {
        try await tab.web.callAsyncJavaScript("return String(\(script))", contentWorld: BrowserTab.world) as? String
            ?? ""
    }
    var text: String { get async throws { try await js("kelpRead.box?.innerText") } }
    func end() { ask.window.orderOut(nil) }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageReading {
        /// Which pages the bar has the button on.
        @Test(.timeLimit(minutes: 1), arguments: pages)
        func onlyAnArticleIsOffered(_ page: (name: String, html: String, has: Bool)) async throws {
            let usual = PageReader.pauses
            defer { PageReader.pauses = usual }
            PageReader.pauses = [0, 100]
            let rig = try await ReadRig(page.html)
            defer { rig.end() }
            if page.has {
                #expect(try await waitFor { rig.reader.offers && !rig.reader.button.isHidden })
            } else {
                await rig.reader.arrived()   // with the time it gives a script to draw one
                #expect(!rig.reader.offers && rig.reader.button.isHidden)
                await rig.reader.open()
                #expect(!rig.reader.on)
            }
        }

        @Test(.timeLimit(minutes: 1)) func theArticleAloneShowsUntilEsc() async throws {
            let rig = try await ReadRig(article)
            defer { rig.end() }
            _ = try await rig.tab.web.evaluateJavaScript("scrollTo(0, 400); 0")
            #expect(try await waitFor { rig.reader.offers })
            rig.reader.button.onClick?()
            #expect(try await waitFor { rig.reader.on && rig.reader.button.isOn == true })
            let text = try await rig.text
            let has = [
                "Low water", "Mara Lind", "The pier at noon", "Words of a line of their own", "one\ntwo",
                "At the ladder",
                "A second part", "Mind the step"
            ]
            for words in has { #expect(text.contains(words), "\(words)") }
            for words in ["Enlarge", "Win a boat", "Home", "Share this", "Not for the eyes", "First!"] {
                #expect(!text.contains(words), "\(words)")
            }
            let formula = try await rig.js("kelpRead.box.querySelector('p:has(math)').textContent")
            #expect(
                formula.split(whereSeparator: \.isWhitespace).joined(separator: " ") == "It is n old and weighs m here")
            #expect(try await rig.js("kelpRead.box.querySelector('h1').textContent") == "Low water")
            #expect(text.components(separatedBy: "Low water").count == 2)   // the heading once
            #expect(try await rig.js("kelpRead.box.querySelectorAll('[onclick],[class],[style],script').length") == "0")
            #expect(try await rig.js("kelpRead.box.querySelectorAll('h2 a').length") == "0")   // it led to itself
            #expect(try await rig.ask.read("String(window.runs)") == "1")
            #expect(try await rig.js("document.body.checkVisibility()") == "false")
            let pictures = "[...kelpRead.box.querySelectorAll('img')].map(one => one.src.split('/').at(-1)).join()"
            #expect(try await rig.js(pictures) == "pier.png,late.png,large.png")
            #expect(try await rig.js("kelpRead.box.querySelectorAll('iframe').length") == "0")
            #expect(try await rig.js("scrollY") == "0")

            // An agent asked about the page gets the article, not the comments.
            let given = await rig.tab.handover("Short?", texts: nil)
            #expect(given.contains("halyard") && !given.contains("First!"))

            // A key is the view's, not the hidden page's.
            _ = try await rig.tab.web.evaluateJavaScript(
                "window.keys = 0; for (const on of [window, document]) on.addEventListener('keydown', () => keys++); 0"
            )
            func press(_ key: String) async throws {
                _ = try await rig.tab.web.evaluateJavaScript(
                    "document.head.dispatchEvent(new KeyboardEvent('keydown', {key: '\(key)', bubbles: true})); 0"
                )
            }
            try await press("j")
            #expect(try await rig.ask.read("String(window.keys)") == "0" && rig.reader.on)
            try await press("Escape")
            #expect(try await waitFor { !rig.reader.on && rig.reader.button.isOn != true })
            #expect(rig.reader.offers)
            #expect(try await rig.js("document.body.checkVisibility() && kelpRead.box === null") == "true")
            #expect(try await rig.js("scrollY") == "400")
            try await press("j")
            #expect(try await rig.ask.read("String(window.keys)") == "2")
        }

        /// What stands right before the text is its opening. A notice of the site isn't.
        @Test(.timeLimit(minutes: 1)) func theOpeningIsKept() async throws {
            let rig = try await ReadRig(
                """
                <div>We use cookies. \(words)</div>
                <main><section>Opening: \(words)</section><div>\(p(4))\(p(4))</div></main>
                """
            )
            defer { rig.end() }
            await rig.reader.open()
            #expect(try await rig.text.contains("Opening:"))
            #expect(try await !rig.text.contains("cookies"))
        }

        /// A link in it goes where it says; the next page is itself, and so is this one after Back.
        @Test(.timeLimit(minutes: 1)) func theViewEndsWithItsPage() async throws {
            let rig = try await ReadRig(article)
            defer { rig.end() }
            await rig.reader.open()
            #expect(rig.reader.on)
            // A site that shows another of its pages without loading it.
            _ = try await rig.tab.web.evaluateJavaScript("history.pushState({}, '', '/next'); 0")
            #expect(try await waitFor { !rig.reader.on })
            #expect(try await waitFor { try await rig.js("kelpRead.box") == "null" })
            await rig.reader.open()
            #expect(rig.reader.on)
            _ = try await rig.tab.web.evaluateJavaScript("location.hash = 'n1'; 0")   // the same page still
            #expect(try await waitFor { rig.tab.web.url?.fragment == "n1" })
            #expect(rig.reader.on)
            try await rig.load(p(1))
            #expect(!rig.reader.on && !rig.reader.offers)
        }

        /// Translated before or after it opens, the view is in the user's language, and the page's own words come back.
        @Test(.timeLimit(minutes: 1), arguments: [true, false])
        func theViewIsTranslated(first: Bool) async throws {
            let rig = try await ReadRig(article)
            defer { rig.end() }
            let translation = rig.tab.translation
            translation.engine = TranslationEngine(state: { _, _ in .ready }) { words, _, _, each in
                for one in words { await each(one.told { "«" + $0 + "»" }) }
            }
            // Kelp's own look at the page: one that ends after Translate was pressed takes the translation back.
            #expect(try await waitFor(40) { translation.language == "en" })
            if first {
                translation.toggle()
                #expect(try await waitFor { try await rig.js("document.body.innerText").contains("«") })
            }
            await rig.reader.open()
            if !first { translation.toggle() }
            #expect(try await waitFor { try await rig.text.contains("«The harbour") })
            #expect(try await !rig.text.contains("««"))
            translation.toggle()
            #expect(try await waitFor { try await !rig.text.contains("«") })
            rig.reader.close()
            #expect(try await waitFor { try await rig.js("document.body.innerText").contains("First!") })
            #expect(try await !rig.js("document.body.innerText").contains("«"))
        }

        /// The key that shows a project's folder beside the agents. An agent's page is itself.
        @Test(.timeLimit(minutes: 1)) func aKeyOpensItUnlessAnAgentWorksThere() async throws {
            let rig = try await ReadRig(article), place = rig.ask.place
            defer { rig.end() }
            #expect(try await waitFor { rig.reader.offers })
            #expect(place.name(of: "workspace.revealInFinder") == "Reading View")
            #expect(try await waitFor { rig.reader.button.toolTip == "Reading View (⌥⌘R)" })
            place.run("workspace.revealInFinder")
            #expect(try await waitFor { rig.reader.on })
            #expect(place.name(of: "workspace.revealInFinder") == "Close Reading View")
            #expect(rig.tab.staysAwake)   // asleep, it would wake as the page
            place.run("workspace.revealInFinder")
            #expect(!rig.reader.on)

            rig.tab.watch().driver = "s1"
            rig.reader.showButton()
            #expect(rig.reader.button.isHidden && !rig.reader.canRead)
            await rig.reader.open()
            #expect(!rig.reader.on)
        }

        /// What the page's own scripts do meanwhile doesn't take the view away.
        @Test(.timeLimit(minutes: 1)) func thePageUnderItKeepsStill() async throws {
            let rig = try await ReadRig(
                article + """
                    <video></video><dialog>Our letter</dialog><script>
                    said = []
                    addEventListener('scroll', () => { said.push('scroll'); history.replaceState({}, '', '/2') })
                    const box = document.querySelector('dialog')
                    box.addEventListener('close', () => said.push('close')); box.showModal()</script>
                    """)
            defer { rig.end() }
            await rig.reader.open()
            #expect(rig.reader.on)
            #expect(try await rig.js("document.querySelectorAll('dialog:modal').length") == "0")
            _ = try await rig.tab.web.evaluateJavaScript("scrollTo(0, 200); 0")
            _ = try await rig.tab.web.evaluateJavaScript("history.replaceState({}, '', '/story?utm_source=x'); 0")
            _ = try await rig.tab.web.callAsyncJavaScript(
                "await new Promise(done => requestAnimationFrame(() => setTimeout(done, 100)))", contentWorld: .page)
            #expect(try await rig.ask.read("said.join()") == "" && rig.reader.on)
            // Selected words are the article's.
            let select =
                "const at = kelpRead.box.querySelector('h1').firstChild;"
                + "getSelection().setBaseAndExtent(at, 0, at, 3)"
            _ = try await rig.tab.web.callAsyncJavaScript(select, contentWorld: BrowserTab.world)
            #expect(try await rig.js("getSelection()") == "Low")
            rig.reader.close()
            #expect(try await waitFor { try await rig.js("document.querySelectorAll('dialog:modal').length") == "1" })
        }

        /// A longer word is looked for from where the shorter one was found, not after it.
        @Test(.timeLimit(minutes: 1)) func aLongerWordStaysWhereItWasFound() async throws {
            let rig = try await ReadRig(article)
            defer { rig.end() }
            await rig.reader.open()
            rig.tab.finding.perform(.showFindPanel)
            let card = try #require(rig.tab.view.allSubviews(of: FindCard.self).first)
            for typed in ["har", "harb", "harbo", "harbour"] {
                card.field.stringValue = typed
                card.onSearch?(typed)
                #expect(try await waitFor { card.total > 1 })
                #expect(card.selected == 0, "\(typed)")
                card.total = -1
            }
        }
        /// Find and a PDF have the article, and nothing of the page under it.
        @Test(.timeLimit(minutes: 1)) func theArticleAloneIsFoundAndSaved() async throws {
            let rig = try await ReadRig(article)
            defer { rig.end() }
            await rig.reader.open()
            #expect(rig.reader.on)
            for (words, has) in [("halyard", true), ("First!", false)] {
                #expect(try await rig.tab.web.find(words).matchFound == has, "\(words)")
            }
            let saved = try #require(PDFDocument(data: try await rig.tab.web.pdf())?.string)
            #expect(saved.contains("At the ladder") && saved.contains("A note"))   // to its end
            #expect(!saved.contains("First!") && !saved.contains("Home"))
        }

        /// A link's page that is still on its way leaves the view as it is.
        @Test(.timeLimit(minutes: 1)) func aSlowLinkKeepsTheViewUntilItsPageComes() async throws {
            let server = try NWListener(using: .tcp, on: .any)   // takes the call and says nothing
            server.newConnectionHandler = { $0.start(queue: .global()) }
            server.start(queue: .global())
            defer { server.cancel() }
            #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
            let rig = try await ReadRig(article)
            defer { rig.end() }
            await rig.reader.arrived()
            await rig.reader.open()
            let port = try #require(server.port).rawValue
            _ = try await rig.tab.web.evaluateJavaScript("location.href = 'http://localhost:\(port)/'; 0")
            #expect(try await waitFor { rig.tab.web.isLoading })
            rig.reader.moved()
            #expect(rig.reader.on)
            rig.tab.web.stopLoading()
            #expect(try await waitFor { !rig.tab.web.isLoading })
            #expect(rig.reader.on)
            #expect(try await rig.text.contains("Low water"))
        }

        /// Whether a site is light is seen on the site.
        @Test(.timeLimit(minutes: 1)) func alwaysDarkLooksAtThePage() async throws {
            let rig = try await ReadRig(article)
            defer {
                SiteLooks.of(rig.ask.app).kept = [:]
                rig.end()
            }
            await rig.reader.open()
            #expect(rig.reader.on)
            await rig.tab.toggleDark(try #require(rig.tab.ownHost))
            #expect(!rig.reader.on)
        }

        /// Hiding parts and an agent's work are for the page itself.
        @Test(.timeLimit(minutes: 1)) func hidingPartsShowsThePage() async throws {
            let rig = try await ReadRig(article)
            defer { rig.end() }
            await rig.reader.open()
            rig.tab.pickParts()
            #expect(!rig.reader.on)
            #expect(try await waitFor { try await rig.js("document.body.checkVisibility()") == "true" })
        }
    }
}
