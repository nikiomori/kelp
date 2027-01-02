import AppKit
import Network
import TestSupport
import Testing
import WebKit
import WorkbenchKit
import os

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

@MainActor
@Test(arguments: [
    ("http://tides.example/a", true), ("http://tides.example:80/", true), ("HTTP://Tides.example", true),
    ("https://tides.example/", false), ("http://tides.example:8080/", false), ("http://localhost/", false),
    ("http://app.localhost/", false), ("http://127.0.0.1/", false), ("http://192.168.1.1/", false),
    ("http://[fe80::1]/", false), ("http://printer.local/", false), ("http://router/", false),
    ("http://plain.example/", false), ("file:///tmp/a.html", false)
])
func theEncryptedVersionIsTriedOnTheWeb(address: String, tries: Bool) throws {
    BrowserTab.plain.insert("plain.example")
    #expect(BrowserTab.triesEncrypted(try #require(URL(string: address))) == tries)
}

/// A SOCKS proxy on this Mac that answers for made-up sites itself, without encryption alone, and notes what was asked
/// for. It refuses the encrypted port, or takes the connection and ends it.
private func proxying(_ asked: OSAllocatedUnfairLock<[String]>, refuses: Bool) async throws
    -> (NWListener, ProxyConfiguration)
{
    let server = try NWListener(using: .tcp, on: .any)
    server.newConnectionHandler = { connection in
        @Sendable func hear(_ then: @escaping @Sendable ([UInt8]) -> Void) {
            connection.receive(minimumIncompleteLength: 3, maximumLength: 10_000) { data, _, _, _ in
                if let data { then([UInt8](data)) } else { connection.cancel() }
            }
        }
        @Sendable func say(_ bytes: [UInt8], ends: Bool = false) {
            connection.send(
                content: Data(bytes), completion: .contentProcessed { _ in if ends { connection.cancel() } })
        }
        connection.start(queue: .global())
        hear { _ in
            say([5, 0])
            hear { wish in   // 5 1 0 3, the name's length, the name, the port
                let name = String(decoding: wish.dropFirst(5).dropLast(2), as: UTF8.self)
                let secure = wish.suffix(2) == [1, 187]
                asked.withLock { $0.append("\(name):\(secure ? 443 : 80)") }
                say([5, secure && refuses ? 5 : 0, 0, 1, 0, 0, 0, 0, 0, 0], ends: secure)
                if !secure {
                    hear { _ in say(Array(http("<title>As written</title>").utf8), ends: true) }
                }
            }
        }
    }
    server.start(queue: .global())
    #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
    let port = try #require(server.port)
    return (server, ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: port)))
}

/// A second of silence, as a player's file.
private let silence: String = {
    func bytes<Number: FixedWidthInteger>(_ number: Number) -> Data {
        withUnsafeBytes(of: number.littleEndian) { Data($0) }
    }
    let size: UInt32 = 16_000
    var file = Data("RIFF".utf8) + bytes(36 + size) + Data("WAVEfmt ".utf8) + bytes(UInt32(16))
    file += bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(8000)) + bytes(UInt32(16_000))
    file += bytes(UInt16(2)) + bytes(UInt16(16)) + Data("data".utf8) + bytes(size) + Data(count: Int(size))
    return "data:audio/wav;base64," + file.base64EncodedString()
}()

extension OneAtATime {
    /// What a page gets before it loads, by its site.
    @MainActor @Suite(.serialized) struct SiteRules {
        /// A site without encryption opens as its address is written, and no second page of it waits for the other one:
        /// where WebKit goes back to the address, and where it doesn't.
        @Test(.timeLimit(minutes: 1), arguments: [true, false])
        func aSiteWithoutEncryptionOpensAsWritten(refuses: Bool) async throws {
            _ = testHome
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            let (server, proxy) = try await proxying(asked, refuses: refuses)
            defer { server.cancel() }
            let tab = BrowserTab(uri: TabURI.agentPage("about:blank", session: "here"), app: AppModel())
            tab.web.configuration.websiteDataStore.proxyConfigurations = [proxy]
            let host = "old\(UUID().uuidString.prefix(6).lowercased()).example"
            tab.load("http://\(host)/")
            #expect(try await waitFor { tab.page.title == "As written" && !tab.web.isLoading })
            #expect(tab.page.url?.absoluteString == "http://\(host)/" && tab.failed == nil && tab.way == .open)
            let first = asked.withLock { $0 }.filter { $0.hasPrefix(host) }
            // WebKit opens a line to the address as written at once, for if the encrypted version gives nothing.
            #expect(first.contains("\(host):443") && first.contains("\(host):80"))
            asked.withLock { $0 = [] }
            tab.load("http://\(host)/two")
            #expect(try await waitFor { tab.page.url?.path == "/two" && !tab.web.isLoading })
            #expect(!asked.withLock { $0 }.contains("\(host):443"))
        }

        /// With no network it is the address as written that failed, and that Reload goes to.
        @Test func aFailedAddressIsTheOneWritten() throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            let written = try #require(URL(string: "http://away.example/a"))
            for (code, goes) in [(NSURLErrorNotConnectedToInternet, false), (NSURLErrorBadURL, true)] {
                tab.asked.asWritten = written
                tab.failed = URL(string: "https://away.example/a")
                #expect(tab.goesAsWritten(NSError(domain: NSURLErrorDomain, code: code)) == goes)
                #expect(tab.failed == written && BrowserTab.plain.contains("away.example") == goes)
                tab.web.stopLoading()
            }
            tab.asked.asWritten = written   // sent on from there to another site, which failed
            tab.failed = URL(string: "https://else.example/")
            #expect(!tab.goesAsWritten(NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL)))
            #expect(tab.failed?.host == "else.example")
        }

        /// A page can't tell this Mac by its screen, its drawing or a sound it makes unheard, unless the site's card
        /// says Off. The page loads again to get it.
        @Test(.timeLimit(minutes: 1)) func theCardTurnsTheProtectionOff() async throws {
            // Drawn in memory: a virtual Mac, as GitHub's, may lose what is drawn with the graphics chip.
            let (server, address) = try await serving { _ in
                http(
                    """
                    <title>Tides</title><script>const c = document.createElement('canvas');
                    const g = c.getContext('2d', { willReadFrequently: true });
                    g.font = '18px serif'; g.fillText('Tides 123', 5, 20); g.fillRect(3, 3, 40, 9);
                    const s = new OfflineAudioContext(1, 5000, 44100), o = s.createOscillator();
                    o.connect(s.destination); o.start(); s.startRendering().then(heard => { window.look =
                        [screen.width + 'x' + screen.height, heard.getChannelData(0).join(), c.toDataURL()] });
                    </script>
                    """)
            }
            let rig = try AskRig(), tab = rig.tab, site = try #require(URL(string: address)?.port)
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                SiteList.tracking.set("http://localhost:\(site)", false, rig.app)
                BrowserHistory.forget(address + "/")
            }
            func look() async throws -> [String] {
                #expect(try await waitFor { try await rig.read("!window.mark && window.look ? 'new' : ''") == "new" })
                return try #require(await tab.web.evaluateJavaScript("window.look") as? [String])
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Tides" && !tab.web.isLoading })
            #expect(tab.rules == [.tracking, .sound] && tab.follows(.tracking) && !tab.follows(.sound))
            var looks = [try await look()]
            for on in [false, true] {
                _ = try await tab.web.evaluateJavaScript("window.mark = 'old'; 0")
                tab.set(.tracking, on)
                #expect(tab.follows(.tracking) == on)
                looks.append(try await look())
            }
            let screen = try #require(rig.window.screen ?? NSScreen.main).frame.size
            #expect(looks[1][0] == "\(Int(screen.width))x\(Int(screen.height))")
            #expect(looks[0][0] != looks[1][0] && looks[0][0] == looks[2][0])
            #expect(looks[0][1] != looks[1][1] && looks[2][1] != looks[1][1], "the sound is the same")
            #expect(looks[0][2] != looks[1][2] && looks[2][2] != looks[1][2], "the drawing is the same: \(looks[1][2])")
        }

        /// Sound waits for a click, also when the page starts it later, unless the site's card says On. A silent film
        /// plays.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func soundWaitsForAClick(on: Bool) async throws {
            let rig = try AskRig(), tab = rig.tab, site = "radio\(on).example"
            defer {
                rig.window.orderOut(nil)
                SiteList.loud.set(site, false, rig.app)
            }
            SiteList.loud.set(site, on, rig.app)
            // It says so in its title: a script of the test's would count as the click.
            tab.web.loadHTMLString(
                """
                <title>Radio</title><body><script>
                const start = muted => {
                    const v = document.createElement('video');
                    [v.muted, v.src] = [muted, '\(silence)'];
                    document.body.append(v);
                    // On a sound output that doesn't run, play() never answers. A no comes all the same, once the clip
                    // is there; without one the page may play.
                    const there = new Promise(done => v.addEventListener('loadeddata', () => setTimeout(done, 300)));
                    const may = there.then(() => v.paused ? new Promise(() => {}) : 'plays');
                    return Promise.race([v.play().then(() => 'plays', () => 'waits'), may]);
                };
                addEventListener('load', async () => {
                    const said = [await start(false)];
                    await new Promise(done => setTimeout(done, 700));
                    document.title = [...said, await start(false), await start(true)].join(' ');
                });
                </script>
                """, baseURL: URL(string: "https://\(site)"))
            let sound = on ? "plays" : "waits"
            #expect(try await waitFor { tab.page.title == "\(sound) \(sound) plays" }, "\(tab.page.title ?? "")")
            #expect(tab.follows(.sound) == on)
            _ = try await tab.web.evaluateJavaScript(
                "start(false).then(said => { document.title = 'then ' + said }); 0")
            #expect(try await waitFor { tab.page.title == "then plays" })
        }

        /// On is heard at once, as the page loads again. Off leaves what plays now, and neither costs a typed text.
        @Test(.timeLimit(minutes: 1), arguments: [(false, true), (true, false)])
        func onIsHeardAtOnce(typed: Bool, loads: Bool) async throws {
            let (server, address) = try await serving { _ in http("<title>Radio</title>") }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(address + "/")
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Radio" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("window.mark = 'here'; 0")
            if typed { tab.holds.typed = [try #require(await tab.frameNow())] }
            tab.set(.sound, true)
            #expect(tab.follows(.sound))
            if loads { #expect(try await waitFor { try await rig.read("window.mark ?? ''").isEmpty }) }
            _ = try await tab.web.evaluateJavaScript("window.mark = 'here'; 0")
            tab.set(.sound, false)
            #expect(!tab.follows(.sound))
            #expect(try await rig.read("window.mark ?? ''") == "here" && !tab.web.isLoading)
        }

        /// An agent's page and a private one have the rules as they are, and nothing to turn.
        @Test(.timeLimit(minutes: 1)) func onlyTheUsersOwnPagesHaveSwitches() async throws {
            _ = testHome
            let app = AppModel(), agents = BrowserTab(uri: TabURI.agentPage("about:blank", session: "here"), app: app)
            agents.web.loadHTMLString("<title>Shop</title>", baseURL: URL(string: "https://shop.example"))
            #expect(try await waitFor { agents.page.title == "Shop" })
            #expect(agents.rules.isEmpty && agents.follows(.tracking) && !agents.follows(.sound))
        }

        /// A card that is still up when its page goes to another site changes nothing there.
        @Test(.timeLimit(minutes: 1)) func aCardsSwitchIsForItsOwnSite() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            tab.web.loadHTMLString("<title>Else</title>", baseURL: URL(string: "https://else.example"))
            #expect(try await waitFor { tab.page.title == "Else" && !tab.web.isLoading })
            let card = SiteCard(tab: tab, site: "mine.example", way: .encrypted, wishes: []) {}
            card.follows(.tracking).wrappedValue = false
            #expect(tab.follows(.tracking) && !SiteList.tracking.has("else.example", rig.app))
        }
    }

    /// The answer to a form that is opened once more, and a page that takes the pointer.
    @MainActor @Suite(.serialized) struct PagesThatAsk {
        private func form(_ asked: OSAllocatedUnfairLock<[String]>) async throws -> (NWListener, String) {
            try await serving { request in
                guard !request.contains("/favicon.ico") else { return http("") }
                asked.withLock { $0.append(String(request.prefix { $0 != " " })) }
                let count = asked.withLock { $0.count }
                return http("<title>Page \(count)</title><form method=post action=/pay><input name=a value=1></form>")
            }
        }

        /// Reload sends a form again only once the user says so. Cancel leaves the page as it is.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aFormIsSentAgainOnlyIfWanted(fromOrigin: Bool)
            async throws
        {
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            let (server, address) = try await form(asked), rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                for page in ["/", "/pay"] { BrowserHistory.forget(address + page) }
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Page 1" && !tab.web.isLoading })
            tab.reloadPage(fromOrigin: fromOrigin)   // no form yet, no question
            #expect(try await waitFor { tab.page.title == "Page 2" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("document.forms[0].submit(); 0")
            #expect(try await waitFor { tab.page.title == "Page 3" && !tab.web.isLoading })
            tab.reloadPage(fromOrigin: fromOrigin)
            #expect(try await rig.answer(false).contains("Send the form again?"))
            #expect(try await waitFor { !tab.web.isLoading })
            #expect(try await rig.read("document.title") == "Page 3" && tab.failed == nil && tab.holds.posted)
            #expect(asked.withLock { $0 } == ["GET", "GET", "POST"])
            tab.reloadPage(fromOrigin: fromOrigin)
            _ = try await rig.answer(true)
            #expect(try await waitFor { tab.page.title == "Page 4" && !tab.web.isLoading })
            #expect(asked.withLock { $0 } == ["GET", "GET", "POST", "POST"])
        }

        /// An agent that reloads such a page isn't asked, and reads that the form was sent again.
        @Test(.timeLimit(minutes: 1)) func anAgentHearsThatItsFormWasSentAgain() async throws {
            _ = testHome
            let asked = OSAllocatedUnfairLock(initialState: [String]()), (server, address) = try await form(asked)
            defer { server.cancel() }
            let tab = BrowserTab(uri: TabURI.agentPage("about:blank", session: "here"), app: AppModel())
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Page 1" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("document.forms[0].submit(); 0")
            #expect(try await waitFor { tab.page.title == "Page 2" && !tab.web.isLoading })
            tab.reloadPage()
            #expect(try await waitFor { tab.page.title == "Page 3" && !tab.web.isLoading })
            #expect(tab.drive?.dialogs.contains { $0.contains("sent again") } == true)
        }

        /// A page that takes the pointer says how to get it back, for a few seconds. The Esc that gives it back does
        /// nothing more. WebKit itself isn't asked here: it would take the pointer of who sits at this Mac.
        @Test func aPageThatTakesThePointerSaysHowToGetItBack() async throws {
            let rig = try AskRig(), tab = rig.tab, box = try #require(tab.view as? BrowserBox)
            defer { rig.window.orderOut(nil) }
            var may: Bool?, stops = 0
            box.stop = {
                stops += 1
                return true
            }
            tab.webViewWantsPointer(tab.web) { may = $0 }
            let pointer = tab.asked.pointer, hint = pointer.hint
            #expect(may == true && pointer.isTaken && hint.superview === tab.web)
            #expect(try await waitFor { hint.alphaValue == 1 })
            pointer.clock.flush()
            #expect(try await waitFor { hint.alphaValue == 0 } && pointer.isTaken)

            let esc = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: rig.window.windowNumber, context: nil, characters: "\u{1B}",
                    charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
            box.keyDown(with: esc)
            #expect(stops == 1)
            tab.webViewLosesPointer(tab.web)
            box.keyDown(with: esc)
            #expect(stops == 1 && !pointer.isTaken)

            let agents = BrowserTab(uri: TabURI.agentPage("about:blank", session: "here"), app: rig.app)
            agents.webViewWantsPointer(agents.web) { may = $0 }
            #expect(may == false && !agents.asked.pointer.isTaken)
        }

        /// A page that hangs hears no Esc, so it loses the pointer with the keyboard, which it has again then.
        @Test func aPageThatHangsLosesThePointer() throws {
            let rig = try AskRig(), tab = rig.tab, window = rig.window
            defer { window.orderOut(nil) }
            #expect(window.makeFirstResponder(tab.web))
            tab.webViewHangs(tab.web)
            #expect(window.firstResponder === tab.web && tab.stuck.words == ["This page isn’t answering"])
            tab.webViewWantsPointer(tab.web) { _ in }
            tab.webViewHangs(tab.web)
            #expect(window.firstResponder === window)
            tab.webViewLosesPointer(tab.web)
            #expect(window.firstResponder === tab.web)
            tab.webViewAnswers(tab.web)
            #expect(tab.stuck.words.isEmpty)
        }

        /// A crash that cost a typed text says so once. One that cost nothing is quiet.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aCrashSaysWhatItCost(typed: Bool) async throws {
            let (server, address) = try await serving { _ in http("<title>Letter</title><textarea></textarea>") }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(address + "/")
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Letter" && !tab.web.isLoading })
            if typed { tab.holds.typed = [try #require(await tab.frameNow())] }
            let process = try #require(tab.webProcess)
            kill(process, SIGKILL)
            #expect(try await waitFor { tab.webProcess.map { $0 != process } == true && !tab.web.isLoading })
            #expect(bannersSay().contains("What you typed on it is gone") == typed)
        }
    }
}
