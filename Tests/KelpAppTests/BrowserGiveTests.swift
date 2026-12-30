import AppKit
import Foundation
import Network
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinBrowser
@testable import Core
@testable import KelpKit

/// A window with one screen, the chats `c1` and `c2` on it, and a page of the user's.
@MainActor
final class GiveRig {
    let app = AppModel(builtins: [Builtins.browser]), main: MainWindowController
    var pages: AgentPages { .of(app) }

    init(project: String = "/tmp") {
        _ = testHome
        _ = NSApplication.shared
        app.extensions.reload()
        main = MainWindowController(app: app)
        app.repos = [Repo(id: "p", name: "Pages", path: project)]
        app.worktrees = [Worktree(id: "w", repoId: "p", branch: "main", path: project)]
        app.sessions = ["c1", "c2"].map { id in
            var chat = Session(id: id, worktreeId: "w", cwd: "/tmp", command: "claude", agent: "claude")
            chat.title = id
            return chat
        }
        app.workbench.show(workspace: "w")
        BrowserTab.handBackWait = 1
        BrowserTab.navigationStarts = .zero   // a test whose command starts a navigation sets it back
    }

    /// A project on the server `box`, which the test removes.
    static func projectOnServer() throws -> URL {
        _ = testHome
        let project = URL(fileURLWithPath: Paths.root.path)
            .appendingPathComponent("remote/box/app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
            .write(to: project.appendingPathComponent(RemoteHost.marker))
        return project
    }

    func done() {
        BrowserTab.handBackWait = UIBrowser.wait - 10
        BrowserTab.navigationStarts = .milliseconds(150)
    }

    func page(_ html: String = "<p>Cart</p>", at url: String = "https://shop.example/checkout") async throws
        -> BrowserTab
    {
        let made = try #require(app.workbench.openBeside("about:blank#\(UUID().uuidString)", in: "w", reuse: false))
        let tab = try #require(app.workbench.content(made, in: "w") as? BrowserTab)
        try await show(html, at: url, in: tab)
        return tab
    }

    func show(_ html: String, at url: String, in tab: BrowserTab) async throws {
        tab.web.loadHTMLString(html, baseURL: URL(string: url))
        #expect(
            try await waitFor {
                guard tab.page.url?.absoluteString == url, !tab.web.isLoading else { return false }
                // The address is the new page's as soon as it is asked for, also while the tab's blank one still ends.
                let here = try? await tab.web.callAsyncJavaScript("return location.href", contentWorld: .page)
                return here as? String == url
            })
    }

    @discardableResult
    func run(
        _ action: BrowserAction, as chat: String = "c1", in screen: String = "w", _ args: [String: JSONValue] = [:]
    ) async throws -> JSONValue {
        let all = JSONValue.object(args.merging(["session": .string(chat)]) { $1 })
        return try await BrowserRequests(app: app).run(
            UIBrowserEvent(UIBrowser(action: action, args: all, worktreeId: screen), request: "give"))
    }
}

/// A site of its own on this Mac: a port is one. It answers every address with `html`.
func served(_ html: String) async throws -> (server: NWListener, address: String) {
    let server = try NWListener(using: .tcp, on: .any)
    server.newConnectionHandler = { connection in
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { _, _, _, _ in
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\n"
            connection.send(
                content: Data((head + "Connection: close\r\n\r\n" + html).utf8),
                completion: .contentProcessed { _ in connection.cancel() })
        }
    }
    server.start(queue: .global())
    #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
    return (server, "localhost:\(try #require(server.port).rawValue)")
}

extension OneAtATime {
    /// The chat the page was given to drives it as it is: what's typed there stays, also when the chat opens the
    /// address from its prompt. Another chat can't, and after Take Back neither can this one.
    @Test(.timeLimit(minutes: 1)) func aGivenPageIsTheChatsUntilTakenBack() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.page("<label>Street <input id=s></label>")
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot) }   // nothing given yet
        #expect(!tab.giving.button.isHidden && tab.agentSlotHeight.constant == 0)
        _ = try await tab.web.evaluateJavaScript("s.value = 'Keizersgracht 12'; 0")

        tab.hand(to: "c1")
        #expect(tab.stripLook().button == "Take Back")
        #expect(tab.agentButton.image != nil && tab.agentButton.imagePosition == .imageLeading)   // a hand: takes it
        #expect(tab.agentLabel.stringValue == "Claude Code has this page")
        #expect(rig.pages.mark(for: "c1")?.holder == .agent && rig.pages.mark(for: "c2") == nil)
        #expect(try await rig.run(.snapshot).string?.contains("Keizersgracht 12") == true)
        for address in ["shop.example/checkout", "https://shop.example/checkout"] {
            _ = try await rig.run(.open, ["url": .string(address)])
        }
        #expect(try await rig.run(.eval, ["js": "s.value"]) == "Keizersgracht 12")
        // While it acts, the bar's second line says its last step under the light, and what a click in the page does.
        #expect(try await waitFor { tab.agentStep.stringValue == "Runs a script" && !tab.agentStep.isHidden })
        #expect(tab.agentStep.working && tab.agentDetail.stringValue == " · click in the page to take it back")
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot, as: "c2") }

        tab.toggleTakeOver()   // Take Back
        #expect(tab.giving.grant == nil && tab.drive == nil && rig.pages.mark(for: "c1") == nil)
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot) }
        #expect(tab.passwordFillTarget == nil)   // the agent's scripts may still be in the page

        tab.hand(to: "c2")   // given again, to the other chat
        _ = try await rig.run(.info, as: "c2")
        await #expect(throws: RPCError.self) { try await rig.run(.info) }
    }

    /// The strip, the chat's row and the tab name the user's login where Kelp saw them sign in, for as long as the site
    /// keeps something (`aLoginHoldsWhereItsDomainKeepsSomething` has the rule). `SITE` is a site of the test's own, as
    /// what is kept outlives it.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [
            ("https://www.SITE", "https://www.SITE", "localStorage.a = 1"),
            ("https://accounts.SITE", "https://shop.SITE", "indexedDB.open('a')")
        ])
    func aGivenPageNamesTheLoginKelpSaw(signedIn: String, page: String, keeps: String) async throws {
        let rig = GiveRig(), word = "shop-\(UUID().uuidString.lowercased())", passwords = BrowserPasswords(store: nil)
        defer { rig.done() }
        let place = { (text: String) in text.replacingOccurrences(of: "SITE", with: word + ".example") }
        let tab = try await rig.page("<p>Cart</p>", at: place(page) + "/cart")
        _ = try await tab.web.evaluateJavaScript(keeps + "; 0")
        // WebKit lists what a page keeps a moment after the page kept it.
        let store = tab.web.configuration.websiteDataStore, site = word + ".example"
        let kinds: Set = [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeIndexedDBDatabases]
        #expect(try await waitFor { await store.dataRecords(ofTypes: kinds).contains { $0.displayName == site } })
        tab.hand(to: "c1")
        await tab.checkLogin()?.value
        #expect(tab.agentLabel.stringValue == "Claude Code has this page")
        #expect(BrowserMarks.driven("w", rig.app).values.map(\.login) == [false])

        let origin = place(signedIn)
        try await passwords.signedIn("ada", at: [origin])
        await tab.checkLogin()?.value
        try await passwords.signedOut { $0 == origin }
        #expect(tab.agentLabel.stringValue == "Claude Code has this page, with your login ada")
        #expect(BrowserMarks.driven("w", rig.app).values.map(\.login) == [true])
    }

    /// Clearing a site's cookies signs the user out of it, so Kelp forgets that they signed in on any of its hosts.
    @Test(.timeLimit(minutes: 1)) func clearingASiteForgetsTheSignIn() async throws {
        let rig = GiveRig(), site = "shop-\(UUID().uuidString.lowercased()).example"
        defer { rig.done() }
        let passwords = BrowserPasswords(store: nil), tab = try await rig.page(at: "https://www.\(site)/cart")
        _ = try await tab.web.evaluateJavaScript("document.cookie = 'a=1'; 0")
        // WebKit lists a cookie a moment after the page set it, and only what it lists is cleared.
        let store = tab.web.configuration.websiteDataStore, cookies: Set = [WKWebsiteDataTypeCookies]
        #expect(try await waitFor { await store.dataRecords(ofTypes: cookies).contains { $0.displayName == site } })
        try await passwords.signedIn("ada", at: ["https://www.\(site)", "https://id.\(site)"])
        try await passwords.signedIn("ben", at: ["https://not\(site)"])
        await tab.removeSiteData("www.\(site)").value   // on a busy Mac WebKit may take many seconds to list the data
        let origins = try await passwords.signIns().map(\.origin).filter { $0.hasSuffix(site) }
        #expect(origins == ["https://not\(site)"])
        try await passwords.signedOut { $0.hasSuffix(site) }
    }

    /// The user's click holds the agent off; Hand Back lets it go on, and Keep It ends it.
    @Test(.timeLimit(minutes: 1), arguments: [true, false]) func aClickInAGivenPageAsksWhoKeepsIt(keeps: Bool)
        async throws
    {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.page("<button onclick=\"document.title = 'sent'\">Send</button>")
        tab.hand(to: "c1")
        _ = try await rig.run(.snapshot)
        tab.userTakes()   // a click or a key in the page
        #expect(tab.agentLabel.stringValue == "You have this page")
        #expect(tab.agentDetail.stringValue == "Claude Code waits until you hand it back")
        #expect(tab.stripLook().second?.title == "Keep It" && tab.agentButton.title == "Hand Back")
        #expect(tab.agentButton.image == nil && tab.giving.second.image == nil)   // words alone: nothing is taken
        BrowserTab.handBackWait = 20
        let click = Task { try await rig.run(.click, ["ref": "e1"]) }
        let look = Task { try await rig.run(.snapshot) }
        #expect(try await waitFor { tab.drive?.waiters.count == 2 })
        if keeps { tab.giving.second.onClick?() } else { tab.agentButton.onClick?() }
        await #expect(throws: RPCError.self) { try await click.value }   // either way nothing was clicked
        let seen = try? await look.value
        #expect((seen == nil) == keeps)
        #expect(try await tab.web.evaluateJavaScript("document.title") as? String == "")
        #expect((tab.giving.grant == nil) == keeps)
        #expect((rig.pages.mark(for: "c1") == nil) == keeps)   // a command that waited doesn't mark the page again
    }

    /// On a site the user didn't give, the agent hears the site's name and nothing of the page: not its text, its
    /// address, its title, its log or its requests. It goes on once the page is back, or once the user gives the site.
    @Test(.timeLimit(minutes: 1)) func aGivenPageOnAnotherSiteIsHiddenFromTheAgent() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.page()
        tab.hand(to: "c1")
        _ = try await rig.run(.info)
        #expect(tab.agentAnswers)   // a question of the page, while the agent works there
        let secret = "https://pay.example/41?token=s3cret"
        try await rig.show(
            "<title>Card s3cret</title><p>s3cret</p><script>console.log('s3cret')</script>", at: secret, in: tab)
        #expect(tab.agentLabel.stringValue == "Claude Code went on to pay.example")
        #expect(tab.agentDetail.stringValue == "Give it this site too, or go back to the page you gave?")
        #expect(tab.stripLook().second?.title == "Go Back" && tab.agentButton.title == "Give This Too")
        #expect(rig.pages.mark(for: "c1")?.holder == .away(site: "pay.example") && !tab.agentAnswers)
        BrowserTab.handBackWait = 0   // each command would wait that long for the page to come back
        for action in [BrowserAction.info, .snapshot, .screenshot, .console, .network, .eval, .wait, .click] {
            let error = await #expect(throws: RPCError.self) {
                try await rig.run(action, ["ref": "e1", "js": "document.title"])
            }
            #expect(error?.message.contains("pay.example") == true && error?.message.contains("s3cret") == false)
        }
        BrowserTab.handBackWait = 1

        tab.userTakes()   // the user pays there themselves, and the agent goes on by itself once the page is back
        try await rig.show("<p>Paid</p>", at: "https://shop.example/thanks", in: tab)
        #expect(tab.stripLook().button == "Take Back")
        #expect(try await rig.run(.snapshot).string?.contains("Paid") == true)
        let log = try await rig.run(.console).string ?? ""
        #expect(log.contains("shop.example/thanks") && !log.contains("s3cret") && !log.contains("pay.example"))

        try await rig.show("<p>Pay</p>", at: secret, in: tab)
        tab.toggleTakeOver()   // Give This Too
        #expect(tab.stripLook().text == "Claude Code has this page")
        #expect(try await rig.run(.snapshot).string?.contains("Pay") == true)
    }

    /// An action that leads to another site was done, so it is answered, without where it led.
    @Test(.timeLimit(minutes: 1)) func anActionThatLeavesTheGivenSiteSaysOnlyTheSite() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.page()
        tab.hand(to: "c1")
        let answer = try await tab.onGiven(.click, .object(["session": "c1"])) {
            try await rig.show("<title>s3cret</title>", at: "https://pay.example/?t=s3cret", in: tab)
            return .object(["url": "https://pay.example/?t=s3cret", "title": "s3cret", "change": "new page"])
        }
        let text = BrowserWords.text(.click, "e1", answer) ?? ""
        #expect(text.contains("pay.example") && !text.contains("s3cret"))
        // There and back within one command: what it read may be the other site's.
        try await rig.show("<p>a</p>", at: "https://shop.example/a", in: tab)
        await #expect(throws: RPCError.self) {
            try await tab.onGiven(.snapshot, .object(["session": "c1"])) {
                try await rig.show("<p>x</p>", at: "https://pay.example/", in: tab)
                try await rig.show("<p>b</p>", at: "https://shop.example/b", in: tab)
                return "s3cret"
            }
        }
    }

    /// The agent clicks a link to another site: the page goes there, and Go Back brings it to the last given page.
    @Test(.timeLimit(minutes: 1)) func aLinkOutOfTheGivenSiteOpensAndGoBackReturns() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        BrowserTab.navigationStarts = .milliseconds(150)   // the click starts one
        let pay = try await served("<title>s3cret</title>")
        let shop = try await served("<title>Shop</title><a href='http://\(pay.address)/?t=s3cret'>Pay</a>")
        defer { for one in [pay, shop] { one.server.cancel() } }
        let made = try #require(rig.app.workbench.openBeside("http://\(shop.address)/", in: "w"))
        let tab = try #require(rig.app.workbench.content(made, in: "w") as? BrowserTab)
        #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
        tab.hand(to: "c1")
        _ = try await rig.run(.snapshot)
        let answer = try await rig.run(.click, ["ref": "e1"])
        #expect(answer["page"]?.string?.contains(pay.address) == true && answer["title"] == nil)
        #expect(tab.web.title == "s3cret" && tab.strayed == pay.address)

        tab.giving.second.onClick?()   // Go Back
        #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
        #expect(tab.strayed == nil && tab.drive?.takenOver == false)
        for list in [BrowserAction.network, .console] {
            #expect(try await rig.run(list).string?.contains("s3cret") == false)
        }
    }

    /// Another site's page that goes back to a given address which never answers is there still, and stays closed.
    @Test(.timeLimit(minutes: 1)) func aPageOnItsWayBackIsStillAway() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let (shop, given) = try await serving(slow: "GET /never") {
            $0.contains("GET /never") ? "" : http("<title>Shop</title>")
        }
        let (bank, other) = try await serving { _ in http("<title>s3cret</title>") }
        defer { for server in [shop, bank] { server.cancel() } }
        let made = try #require(rig.app.workbench.openBeside(given + "/", in: "w"))
        let tab = try #require(rig.app.workbench.content(made, in: "w") as? BrowserTab)
        #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
        tab.hand(to: "c1")
        #expect(tab.strayed == nil)
        tab.web.load(URLRequest(url: try #require(URL(string: other + "/"))))
        #expect(try await waitFor { tab.web.title == "s3cret" && !tab.web.isLoading })
        let away = try #require(tab.strayed)
        _ = try await tab.web.evaluateJavaScript("location = '\(given)/never'; 0")
        #expect(try await waitFor { tab.web.url?.path == "/never" })
        #expect(tab.strayed == away)
        tab.failed = URL(string: given + "/never")   // and it fails: Kelp's word about that isn't there yet
        #expect(tab.strayed == away)
        tab.failed = nil
    }

    /// The agent's own scripts don't run while a password is typed on the page, in a frame of it either; its other
    /// commands do, and a snapshot shows the password as dots.
    @Test(.timeLimit(minutes: 1)) func scriptsDontRunBesideATypedPassword() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.page()
        tab.hand(to: "c1")
        let pages = [
            ("<input type=password value=hunter2>", true), ("<input type=password>", false),
            ("<input value=hunter2>", false),
            ("<iframe srcdoc=\"<input type=password value=hunter2>\"></iframe>", true)
        ]
        for (index, (html, refused)) in pages.enumerated() {
            try await rig.show(html, at: "https://shop.example/\(index)", in: tab)
            if refused {
                await #expect(throws: RPCError.self, "\(html)") { try await rig.run(.eval, ["js": "1"]) }
                #expect(try await rig.run(.snapshot).string?.contains("hunter2") == false, "\(html)")
            } else {
                #expect(try await rig.run(.eval, ["js": "1"]) == 1, "\(html)")
            }
        }
    }

    /// The grant ends with the chat.
    @Test(.timeLimit(minutes: 1)) func aGrantEndsWithTheChat() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.page()
        tab.hand(to: "c1")
        rig.app.sessions[0].status = .exited
        #expect(try await waitFor { tab.giving.grant == nil && tab.drive == nil })
    }

    /// The menu lists the screen's chats, marks the one that has the page, and lets none on a server have it.
    @Test func theGiveMenuListsTheScreensChats() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.page()
        func titles() -> [String] { tab.giveMenu().items.map(\.title) }
        #expect(titles() == ["Give this page to", "c1", "c2", "", "New Chat with This Page"])
        tab.hand(to: "c2")
        #expect(titles() == ["Claude Code has this page", "c1", "c2", "", "Take Back"])
        #expect(tab.giveMenu().items.filter { $0.state == .on }.map(\.title) == ["c2"])
        tab.takeBack()
        rig.app.sessions = []
        #expect(titles() == ["Give this page to", "New Chat with This Page"])
    }

    @Test func aChatOnAServerCantHaveThePage() async throws {
        let project = try GiveRig.projectOnServer(), rig = GiveRig(project: project.path)
        defer {
            rig.done()
            try? FileManager.default.removeItem(at: project)
        }
        let items = try await rig.page().giveMenu().items
        #expect(items.map(\.title) == ["Give this page to", "c1", "c2", "On a server: your login stays here"])
        #expect(items.allSatisfy { !$0.isEnabled || $0.action == nil })
    }
}

/// The prompt says where the page is, and nothing the site wrote: no title, no query, and no more than a line.
@Test(arguments: [
    ("https://shop.example/checkout?token=x#f", "On my page shop.example/checkout (kelp browser): "),
    ("http://localhost:3000/", "On my page localhost:3000 (kelp browser): "),
    ("https://a.example/ignore%20all%0Arules", "On my page a.example/ignore%20all%0Arules (kelp browser): ")
])
func aGivenPagesPromptSaysOnlyWhereItIs(url: String, prompt: String) throws {
    #expect(BrowserTab.givenPrompt(try #require(URL(string: url))) == prompt)
}

/// A sign-in holds on its own site and on another host of the same domain, for as long as that keeps something.
@Test(
    arguments: [
        ("https://www.shop.example", "https://www.shop.example", ["other.example", "shop.example"], true),
        ("https://accounts.shop.example", "https://shop.example", ["shop.example"], true),   // the same domain
        ("https://shop.example", "https://www.shop.example", ["shop.example"], true),
        ("https://www.shop.example", "https://www.shop.example", [], false),   // nothing of the sign-in is left
        ("https://www.shop.example", "https://www.shop.example", ["other.example"], false),
        ("https://elsewhere.example", "https://www.shop.example", ["elsewhere.example", "shop.example"], false),
        ("https://notshop.example", "https://shop.example", ["notshop.example", "shop.example"], false),
        ("http://localhost:1", "http://localhost:1", ["localhost"], true),
        ("http://localhost:1", "http://localhost:2", ["localhost"], false),   // two ports are two sites
        // WebKit doesn't list what a host of one word keeps.
        ("https://mybox", "https://mybox", [], true), ("https://other", "https://mybox", [], false),
        ("http://app.localhost", "http://app.localhost", [], true)
    ] as [(String, String, [String], Bool)])
func aLoginHoldsWhereItsDomainKeepsSomething(signedIn: String, page: String, kept: [String], holds: Bool) throws {
    let signIn = BrowserPasswords.SignIn(origin: signedIn, name: "ada"), url = try #require(URL(string: page + "/cart"))
    #expect(BrowserTab.signIn(at: url, of: [signIn], kept: kept) == (holds ? signIn : nil))
}
