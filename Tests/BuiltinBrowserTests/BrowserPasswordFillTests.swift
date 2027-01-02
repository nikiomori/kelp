import AppKit
import Core
import CorePasswords
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private let site = "https://signin.example.test:8443"
private let synthetic = #"test-only'\"<&\\"#

@MainActor private func loadForm(_ html: String, in tab: BrowserTab, at origin: String = site) async throws {
    let url = try #require(URL(string: origin + "/login"))
    if tab.web.bounds.width < 200 || tab.web.bounds.height < 200 {
        tab.web.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
    }
    tab.web.loadHTMLString(html, baseURL: url)
    try #require(try await waitFor { tab.web.url == url && !tab.web.isLoading })
}

@MainActor @Test(.timeLimit(minutes: 1)) func browserPasswordFillSignsInWithoutSubmitting() async throws {
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    try await loadForm(
        """
        <form action='/session'><input id='coupon' value='keep'><label>Email <input id='who'></label>
        <input id='pw' type='password' autocomplete='current-password'><button>Log in</button></form>
        <script>
        window.events = [];
        for (const type of ['input','change','submit']) document.addEventListener(type, e => {
          events.push(e.target.id + ':' + type); if (type === 'submit') e.preventDefault();
        });
        </script>
        """, in: tab)
    let target = try #require(tab.passwordFillTarget)
    let login = try #require(BrowserPasswords.Login(site: site, username: "test@example.test"))
    #expect(try await tab.fillPassword(synthetic, for: login, at: target))
    let correct = try await tab.web.callAsyncJavaScript(
        """
        return who.value === username && pw.value === password && coupon.value === 'keep'
          && events.join(',') === 'who:input,who:change,pw:input,pw:change';
        """, arguments: ["username": login.username, "password": synthetic], in: nil, contentWorld: .page)
    #expect(correct as? Bool == true)
    // Even an old shared-tab handle must not let an agent inspect the filled page.
    await #expect(throws: RPCError.self) { try await tab.browse(.eval, .object(["js": "pw.value"])) }
}

@MainActor @Test(.timeLimit(minutes: 1)) func browserPasswordFillRejectsUnsafeForms() async throws {
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    try await loadForm("<main></main>", in: tab)
    let target = try #require(tab.passwordFillTarget)
    let login = try #require(BrowserPasswords.Login(site: site, username: "test"))
    let forms = [
        "<form action='https://signin.example.test/session'><input type=password></form>",
        "<form id='f'><input type=password></form><button form='f' formaction='https://other.example.test/'>Go</button>",
        "<form><input type=password autocomplete='new-password'></form>",
        "<form><input type=password><button>Create an account</button></form>",
        "<h1>Create an account</h1><form><input type=email><input type=password><button>Continue</button></form>",
        "<form><input type=password><input type=password></form>",
        "<form style='opacity:0'><input type=password></form>",
        "<form><fieldset disabled><input type=password></fieldset></form>",
        "<form><input type=password readonly></form>"
    ]
    for html in forms {
        _ = try await tab.web.callAsyncJavaScript(
            "document.body.innerHTML = html;", arguments: ["html": html], in: nil, contentWorld: .page)
        #expect(try await !tab.fillPassword(synthetic, for: login, at: target), "\(html)")
        #expect(try await tab.web.evaluateJavaScript("document.querySelector('input').value === ''") as? Bool == true)
    }
    // A subframe is never a candidate, even if its origin matches and its fields are visible.
    _ = try await tab.web.evaluateJavaScript(
        "document.body.innerHTML = '<iframe></iframe>'; frames[0].document.body.innerHTML = '<form><input type=password></form>'; true"
    )
    #expect(try await !tab.fillPassword(synthetic, for: login, at: target))
    #expect(
        try await tab.web.evaluateJavaScript("frames[0].document.querySelector('input').value === ''") as? Bool == true)
    _ = try await tab.web.evaluateJavaScript("document.body.innerHTML = '<form><input type=password></form>'; true")
    #expect(try await tab.fillPassword(synthetic, for: login, at: target))
    #expect(
        try await tab.web.callAsyncJavaScript(
            "return document.querySelector('input').value === password;", arguments: ["password": synthetic], in: nil,
            contentWorld: .page) as? Bool == true)
    _ = try await tab.web.evaluateJavaScript(
        "document.body.innerHTML = '<form><input><input type=password></form>'; true")
    #expect(try await tab.fillPassword(synthetic, for: login, at: target))
    #expect(try await tab.web.evaluateJavaScript("document.querySelector('input').value") as? String == login.username)
}

@MainActor @Test(.timeLimit(minutes: 1)) func browserPasswordFillRejectsChangedOriginStoreOrDriver() async throws {
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    let form = "<form><input type=password></form>"
    try await loadForm(form, in: tab)
    let target = try #require(tab.passwordFillTarget)
    let login = try #require(BrowserPasswords.Login(site: site, username: "test"))
    let otherStore = BrowserTab.PasswordFillTarget(origin: target.origin, store: UUID())
    #expect(try await !tab.fillPassword(synthetic, for: login, at: otherStore))
    try await loadForm(form, in: tab, at: "https://signin.example.test")   // same host, different port
    #expect(try await !tab.fillPassword(synthetic, for: login, at: target))
    try await loadForm(form, in: tab)
    tab.loginSite = "signin.example.test"
    #expect(tab.passwordFillTarget == nil)
    #expect(try await !tab.fillPassword(synthetic, for: login, at: target))
    tab.loginSite = nil
    tab.watch().takenOver = true   // handing the page to the human doesn't make it a personal tab
    #expect(tab.passwordFillTarget == nil)
    #expect(try await !tab.fillPassword(synthetic, for: login, at: target))
    #expect(try await tab.web.evaluateJavaScript("document.querySelector('input').value === ''") as? Bool == true)
    let agent = BrowserTab(uri: TabURI.agentPage("about:blank"), app: AppModel())
    try await loadForm(form, in: agent)
    #expect(agent.passwordFillTarget == nil)
    #expect(try await !agent.fillPassword(synthetic, for: login, at: target))
    #expect(try await agent.web.evaluateJavaScript("document.querySelector('input').value === ''") as? Bool == true)
    let key = "about:blank#opened-\(UUID().uuidString)"
    BrowserTab.opened[key] = (
        WKWebView(frame: .zero, configuration: WKWebViewConfiguration()), PageConditions(), nil
    )
    let popup = BrowserTab(uri: key, app: AppModel())
    try await loadForm(form, in: popup)
    #expect(popup.passwordFillTarget == nil)
    #expect(try await !popup.fillPassword(synthetic, for: login, at: target))
    #expect(try await popup.web.evaluateJavaScript("document.querySelector('input').value === ''") as? Bool == true)
}

extension OneAtATime {
    /// A shared-tab reference from a previous launch survives in UI state. Once its restored page was used to fill
    /// a password, the agent's next approved open must get a different web view (with the same login cookies).
    @Test(.timeLimit(minutes: 1)) func browserPasswordFillKeepsARestoredTabPrivate() async throws {
        _ = testHome
        _ = NSApplication.shared
        let app = AppModel(builtins: [Builtins.browser])
        app.extensions.reload()
        let main = MainWindowController(app: app)
        defer { withExtendedLifetime(main) {} }
        app.repos = [Repo(id: "p", name: "Pages", path: "/tmp")]
        app.worktrees = [Worktree(id: "w", repoId: "p", branch: "main", path: "/tmp")]
        let bench = app.workbench
        bench.show(workspace: "w")
        let ref = try #require(bench.openBeside("about:blank", in: "w"))
        let tab = try #require(bench.content(ref, in: "w") as? BrowserTab)
        try await loadForm("<form><input type=password></form>", in: tab)
        try #require(try await waitFor { bench.loadedTabs("w")?.first { $0.id == ref.id }?.uri == site + "/login" })
        let key = "browserLogin/w/chat/signin.example.test"
        app.uiState[key] = .string(ref.id)
        let target = try #require(tab.passwordFillTarget)
        let login = try #require(BrowserPasswords.Login(site: site, username: "test"))
        try #require(try await tab.fillPassword(synthetic, for: login, at: target))

        let open = UIBrowser(
            action: .open, args: .object(["url": "about:blank", "session": "chat", "yourLogin": "signin.example.test"]),
            worktreeId: "w")
        _ = try await BrowserRequests(app: app).run(UIBrowserEvent(open, request: "reopen"))
        let nextID = try #require(app.uiState[key]?.string)
        #expect(nextID != ref.id)
        let next = try #require(bench.loadedTabs("w")?.first { $0.id == nextID })
        let shared = try #require(bench.content(next, in: "w") as? BrowserTab)
        #expect(shared.web !== tab.web && shared.passwordFillTarget == nil)
        #expect(tab.drive == nil && tab.loginSite == nil)
    }
}
