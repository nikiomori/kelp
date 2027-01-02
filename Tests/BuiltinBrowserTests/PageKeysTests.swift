import AppKit
import DesignKit
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageKeysTests {
        /// ⌘F, ⌘+ and ⌘R are the page's when it has a use for them, else the browser's.
        @Test(.timeLimit(minutes: 1), arguments: [true, false]) func aPageHasItsOwnKeysFirst(takes: Bool) async throws {
            let rig = try AskRig(), tab = rig.tab, box = try #require(tab.view as? BrowserBox)
            defer { rig.window.orderOut(nil) }
            var did: [String] = []
            box.find = { _ in did.append("f") }
            box.zoom = { did.append($0 == 1 ? "=" : "?") }
            box.reload = { did.append("r") }
            tab.web.loadHTMLString(
                """
                <title>Sheet</title><script>var had = '';
                addEventListener('keydown', e => { if (e.metaKey) { had += e.key; if (\(takes)) e.preventDefault() } })
                </script>
                """, baseURL: URL(string: "https://sheet.example/"))
            #expect(try await waitFor { tab.page.title == "Sheet" && !tab.web.isLoading })
            #expect(rig.window.makeFirstResponder(tab.web))
            for (index, (letter, code)) in [("f", 3), ("=", 24), ("r", 15)].enumerated() {
                let key = try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: .command,
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: rig.window.windowNumber,
                        context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false,
                        keyCode: UInt16(code)))
                #expect(rig.window.performKeyEquivalent(with: key))
                #expect(try await waitFor { try await rig.read("had").count == index + 1 })
                if !takes { #expect(try await waitFor { did.count == index + 1 }) }
            }
            #expect(did == (takes ? [] : ["f", "=", "r"]))
        }

        /// Under Kelp's own word about a page that failed, the keys are the browser's.
        @Test func aFailedPageHearsNoKeys() throws {
            let rig = try AskRig(), box = try #require(rig.tab.view as? BrowserBox)
            defer { rig.window.orderOut(nil) }
            rig.tab.failed = URL(string: "https://tides.example/")
            #expect(!box.isHeard())
        }

        /// What was counted on a page isn't said of the next one.
        @Test(.timeLimit(minutes: 1)) func theNextPageHasNoCountOfTheLast() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            func go(_ title: String) async throws {
                tab.web.loadHTMLString(
                    "<title>\(title)</title><p>tide tide", baseURL: URL(string: "https://a.example/"))
                #expect(try await waitFor { tab.page.title == title && !tab.web.isLoading })
            }
            try await go("One")
            tab.finding.perform(.showFindPanel)
            let card = try #require(tab.view.allSubviews(of: FindCard.self).first)
            card.field.stringValue = "tide"
            card.onSearch?("tide")
            #expect(try await waitFor { card.total == 2 })
            try await go("Two")
            #expect(card.total == -1)
        }

        /// A page from a file or a picture of another page's own (`blob:`) has no site, and is sized all the same.
        @Test(.timeLimit(minutes: 1)) func aPageOfNoSiteIsSizedToo() async throws {
            let rig = try AskRig(), tab = rig.tab, kept = PageZoom.kept
            defer { rig.window.orderOut(nil) }
            tab.web.loadHTMLString("<title>Slip</title>", baseURL: nil)
            #expect(try await waitFor { tab.page.title == "Slip" || tab.web.title == "Slip" })
            tab.zoom(1)
            #expect(tab.web.pageZoom == 1.15 && PageZoom.kept == kept)
        }

        /// A translated page that Back shows again has its own words, so it can be translated again.
        @Test(.timeLimit(minutes: 1)) func aTranslatedPageLeavesAsItWas() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            tab.web.loadHTMLString("<title>Meer</title><p>Guten Morgen", baseURL: URL(string: "https://meer.example/"))
            #expect(try await waitFor { tab.page.title == "Meer" && !tab.web.isLoading })
            let words = try await tab.web.callAsyncJavaScript(
                PageTranslation.script + """

                    kelpWords.start('en');
                    for (let id = 1; id < 9; id++) kelpWords.put(id, [[-1, 'Good morning']]);
                    const read = [document.body.innerText.trim()];
                    dispatchEvent(new PageTransitionEvent('pagehide', { persisted: true }));
                    return [...read, document.body.innerText.trim(), String(kelpWords.into)];
                    """, contentWorld: BrowserTab.world)
            #expect(words as? [String] == ["Good morning", "Guten Morgen", "null"])
        }
    }
}
