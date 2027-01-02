import AppKit
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// The small window an extension opens for a page of its own, as Bitwarden does when a site asks for a passkey.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BrowserExtensionPopup {
        /// Asks as Bitwarden does: beside the window the page is in, until something is picked or the window closes.
        private static let files = [
            "back.js": """
            let picked;
            chrome.runtime.onMessage.addListener((asked, from, answer) => {
                if (asked.pick) return void picked(asked.pick);
                if (asked.look) {
                    const seen = (chrome.extension.getViews?.() ?? []).map(view => view.location.href);
                    chrome.runtime.getContexts({ contextTypes: ['TAB'] }).then(open =>
                        answer([...seen, ...open.map(one => one.documentUrl)].join()));
                    return true;
                }
                (async () => {
                    const under = await chrome.windows.get(from.tab.windowId);
                    const own = await chrome.windows.create({
                        type: 'popup', focused: true, width: 380, height: 400, left: under.left + under.width - 395,
                        top: under.top + 90, url: asked.url ?? chrome.runtime.getURL('pop.html')
                    });
                    if (asked.url) return answer(own.type);
                    const pick = await new Promise(done => {
                        picked = done;
                        chrome.windows.onRemoved.addListener(id => { if (id === own.id) done('closed'); });
                    });
                    if (pick !== 'closed') await chrome.windows.remove(own.id);
                    answer(`${own.type} ${pick} ${(await chrome.windows.getAll()).length}`);
                })();
                return true;
            });
            """,
            "say.js": """
            const url = new URLSearchParams(location.search).get('open') ?? undefined;
            chrome.runtime.sendMessage({ url }).then(said => { document.documentElement.dataset.said = said; });
            """,
            "pop.html": "<title>Passkeys</title><script src=\"pop.js\"></script>",
            "pop.js": """
            globalThis.pick = () => { chrome.runtime.sendMessage({ pick: 'robin' }); };
            globalThis.look = () => chrome.runtime.sendMessage({ look: true });
            if (location.search) document.write(`<img src="${location.search.slice(1)}">`);
            """
        ]

        /// Runs `body` with a page open that asks the extension at once. Kelp's window is at the top right of the screen,
        /// `over` points past its edge.
        @available(macOS 15.4, *)
        private func asked(
            by page: String, over: CGFloat = 0, _ body: (AskRig, WebExtensions, AddedExtension) async throws -> Void
        ) async throws {
            let folder = try extensionFolder(
                """
                {"manifest_version": 3, "name": "Made for a test", "short_name": "Made", "version": "1",
                 "background": {"service_worker": "back.js"}, "permissions": ["tabs"],
                 "action": {"default_popup": "pop.html"},
                 "host_permissions": ["*://*/*"], "content_scripts": [{"matches": ["*://*/*"], "js": ["say.js"]}]}
                """, Self.files)
            let rig = try AskRig(), id = "7E57-POPUP", all = WebExtensions.of(rig.app)
            defer {
                all.turn(id, on: false)
                all.stop(id)
                WebExtensionFiles.remove(id)
                rig.window.orderOut(nil)
            }
            let window = rig.window, screen = try #require(NSScreen.main).visibleFrame
            window.setContentSize(NSSize(width: 800, height: 560))
            window.setFrameOrigin(
                NSPoint(x: screen.maxX - window.frame.width + over, y: screen.maxY - window.frame.height))
            _ = try await OneAtATime().runFromStore(folder, as: id, in: rig)
            rig.tab.web.loadHTMLString("<p>hello</p>", baseURL: URL(string: page))
            try await body(rig, all, try #require(all.added.first))
        }
        private func said(_ rig: AskRig) async throws -> String {
            try await rig.read("document.documentElement.dataset.said ?? ''")
        }

        /// It stands where the extension wants it, but never past the edge of the screen.
        @Test(.timeLimit(minutes: 1), arguments: [("robin", 0.0), ("closed", 100.0)])
        func aPasskeyIsPickedInASmallWindow(end: String, over: CGFloat) async throws {
            guard #available(macOS 15.4, *) else { return }
            try await asked(by: "https://a.example", over: over) { rig, all, _ in
                let tabs = rig.place.tabs.pages.count
                #expect(try await waitFor(20) { all.popups.first?.page.web.title == "Passkeys" })
                let popup = try #require(all.popups.first), under = rig.window.frame
                #expect(popup.isVisible && popup.parent === rig.window && popup.title == "Made")
                #expect(popup.frame.size == NSSize(width: 380, height: 400))
                #expect(popup.frame.maxX == under.maxX - max(15, over))
                #expect(popup.frame.maxY == under.maxY - 90)
                if end == "robin" {
                    _ = try await popup.page.web.evaluateJavaScript("pick()")
                } else {
                    let key = try #require(
                        NSEvent.keyEvent(   // ⌘W with a Russian layout
                            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                            windowNumber: popup.windowNumber, context: nil, characters: "ц",
                            charactersIgnoringModifiers: "ц", isARepeat: false, keyCode: 13))
                    #expect(popup.performKeyEquivalent(with: key))
                }
                #expect(try await waitFor(20) { try await said(rig) == "popup \(end) 1" })
                #expect(all.popups.isEmpty && !popup.isVisible && popup.parent == nil)
                #expect(rig.place.tabs.pages.count == tabs)
            }
        }

        /// Bitwarden's background looks at its open pages every ten seconds. WebKit crashed there, and the window went.
        @Test(.timeLimit(minutes: 1)) func theBackgroundLooksAtItsPages() async throws {
            guard #available(macOS 15.4, *) else { return }
            try await asked(by: "https://a.example") { _, all, _ in
                #expect(try await waitFor(20) { all.popups.first?.page.web.title == "Passkeys" })
                let popup = try #require(all.popups.first), web = popup.page.web
                let seen = try await web.callAsyncJavaScript("return await look()", contentWorld: .page) as? String
                #expect(seen == web.url?.absoluteString)
                #expect(popup.isVisible)
            }
        }

        /// Until its page has come it has the window's own colour, and then the page's paper: white, as this one says
        /// nothing of a dark look. White from the start would flash in a dark window.
        @Test(.timeLimit(minutes: 1), arguments: [("/slow", 0.0), ("/", 1.0)])
        func aWindowDoesntFlash(picture: String, paper: CGFloat) async throws {
            guard #available(macOS 15.4, *) else { return }
            let (server, address) = try await serving(slow: "/slow") { _ in "" }
            defer { server.cancel() }
            try await asked(by: "https://a.example/?open=pop.html%3F\(address)\(picture)") { rig, all, _ in
                #expect(try await waitFor(20) { all.popups.first?.page.web.title == "Passkeys" })
                let popup = try #require(all.popups.first)
                #expect(popup.effectiveAppearance.name == rig.window.effectiveAppearance.name)
                let isRight = try await waitFor {
                    let shot = try await popup.page.web.takeSnapshot(configuration: nil)
                    let corner = shot.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.colorAt(x: 5, y: 5)
                    return corner?.alphaComponent == paper
                }
                #expect(isRight)
            }
        }

        /// Turned off with a page of its own open, in its window, in a tab or under its button, and on again: its
        /// background answers, and the tab has its page again. On macOS 27.3.1 WebKit starts none after one that went
        /// before its last page.
        @Test(.timeLimit(minutes: 1), arguments: ["window", "tab", "button"])
        func anExtensionStartsAgain(page: String) async throws {
            guard #available(macOS 15.4, *) else { return }
            try await asked(by: "https://a.example") { rig, all, one in
                let hasOpened = try await waitFor(20) { all.popups.first?.page.web.title == "Passkeys" }
                try #require(hasOpened)
                @MainActor func own() -> BrowserTab? {
                    rig.place.live.values.first { $0.web.url?.path == "/pop.html" && $0.web.title == "Passkeys" }
                }
                if page != "window" { all.popups.first?.close() }
                if page == "tab" {
                    rig.place.open("webkit-extension://\(one.id.lowercased())/pop.html", inPrivate: false)
                    let isThere = try await waitFor(20) { own() != nil }
                    try #require(isThere)
                }
                if page == "button" {
                    let context = try #require(all.running[one.id])
                    context.performAction(for: rig.tab)
                    let isHeld = try await waitFor(20) {
                        guard let action = context.action(for: rig.tab), action.popupPopover?.isShown == true else {
                            return false
                        }
                        return all.ownPages.object(forKey: action.popupWebView) === context
                    }
                    try #require(isHeld)
                }
                let first = own()
                all.turn(one.id, on: false)
                let isOff = try await waitFor { all.running.isEmpty && all.popups.isEmpty }
                try #require(isOff)
                all.turn(one.id, on: true)
                let isOn = try await waitFor(20) { all.running[one.id] != nil }
                try #require(isOn)
                rig.tab.web.loadHTMLString("<p>hello</p>", baseURL: URL(string: "https://a.example"))
                let opensAgain = try await waitFor(20) { all.popups.first?.page.web.title == "Passkeys" }
                #expect(opensAgain)
                let hasItsTab = try await waitFor(20) { page != "tab" || own().map { $0 !== first } == true }
                #expect(hasItsTab)
            }
        }

        /// While a page of its own is open its background is asked for again and again, so it never idles away under the
        /// page; not once the page is gone.
        @Test(.timeLimit(minutes: 1)) func aBackgroundStaysForItsPages() async throws {
            guard #available(macOS 15.4, *) else { return }
            final class Asked: WKWebExtensionContext {
                var times = 0
                override var isLoaded: Bool { true }
                override func loadBackgroundContent(completionHandler: @escaping ((any Swift.Error)?) -> Void) {
                    times += 1
                }
            }
            let folder = try extensionFolder(
                """
                {"manifest_version": 3, "name": "Made", "version": "1", "background": {"service_worker": "back.js"}}
                """, ["back.js": ""])
            let context = Asked(for: try await WKWebExtension(resourceBaseURL: folder)), all = WebExtensions(AppModel())
            all.awakeEvery = .milliseconds(20)
            var page: WKWebView? = WKWebView()
            let held = all.hold(try #require(page), of: context)
            let isKept = try await waitFor { context.times > 3 }
            #expect(isKept)
            page = nil
            try await held?.value   // it ends with the page
        }

        /// A background with no window of its extension's in sight has the priority of a page that is: at WebKit's own a
        /// busy Mac gives it no time, and a site that asked for a passkey waits.
        @Test(.timeLimit(minutes: 1)) func aBackgroundHasAShownPagesPriority() async throws {
            guard #available(macOS 15.4, *) else { return }
            try await asked(by: "https://a.example/?open=http://127.0.0.1:9/window") { rig, all, one in
                let hasAnswered = try await waitFor(20) { try await said(rig) == "normal" }
                try #require(hasAnswered && all.popups.isEmpty)
                let context = try #require(all.running[one.id])
                let web = try #require(context.value(forKey: "_backgroundWebView") as? WKWebView)
                let inSight = 1   // WebKit's `_WKWebProcessState`; 2 is out of sight
                let isServed = try await waitFor { web.value(forKey: "_webProcessState") as? Int == inSight }
                #expect(isServed)
            }
        }

        /// The window doesn't say where its page is from, so a site never shows in it, and it goes with its extension.
        @Test(.timeLimit(minutes: 1)) func aSiteOpensInATabInstead() async throws {
            guard #available(macOS 15.4, *) else { return }
            func isOpen(_ site: String, in rig: AskRig) -> Bool {
                rig.place.tabs.pages.contains { $0.address.hasPrefix(site) }
            }
            try await asked(by: "https://a.example/?open=http://127.0.0.1:9/window") { rig, all, _ in
                let isTabs = try await waitFor(20) { try await said(rig) == "normal" }   // the tabs' window
                #expect(isTabs)
                #expect(isOpen("http://127.0.0.1:9/window", in: rig) && all.popups.isEmpty)
            }
            try await asked(by: "https://a.example") { rig, all, one in
                #expect(try await waitFor(20) { all.popups.first?.page.web.title == "Passkeys" })
                let popup = try #require(all.popups.first), web = popup.page.web
                _ = try await web.evaluateJavaScript("location.href = 'http://127.0.0.1:9/link'")
                #expect(try await waitFor { isOpen("http://127.0.0.1:9/link", in: rig) })
                #expect(web.title == "Passkeys" && popup.isVisible)
                all.turn(one.id, on: false)
                #expect(try await waitFor { all.popups.isEmpty && !popup.isVisible })
            }
        }
    }
}
