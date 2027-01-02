import AppKit
import SwiftUI
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import Core
@testable import CorePasswords
@_spi(Window) @testable import KelpKit

private typealias Login = BrowserPasswords.Login

/// A page of the user's in a window, at a site of its own, whose passwords are gone once `body` is done.
@MainActor private func withPage(_ html: String, _ body: (LoginPage) async throws -> Void) async throws {
    _ = TestIsolation.root
    _ = NSApplication.shared
    let page = LoginPage()
    try await page.load(html)
    let logins: () async throws -> Void = {
        for login in try await page.passwords.logins(for: page.site) { try await page.passwords.remove(login) }
    }
    do { try await body(page) } catch {
        try await logins()
        throw error
    }
    page.tab.logins.closeList()
    try await logins()
}

@MainActor private final class LoginPage {
    let tab = BrowserTab(uri: "about:blank", app: AppModel()),
        site = "https://\(UUID().uuidString.lowercased()).example.test"
    let passwords = BrowserPasswords(store: nil)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true)

    init() {
        window.isReleasedWhenClosed = false
        window.contentView = tab.view
        window.orderFront(nil)
        tab.view.layoutSubtreeIfNeeded()
    }
    isolated deinit { window.close() }

    func load(_ html: String, path: String = "/login") async throws {
        let url = try #require(URL(string: site + path))
        tab.web.loadHTMLString(html, baseURL: url)
        try #require(try await waitFor { tab.web.url == url && !tab.web.isLoading })
    }
    func save(_ name: String, _ password: String) async throws {
        try await passwords.save(password, for: try #require(Login(site: site, username: name)))
    }
    func saved(_ name: String) async throws -> String? {
        let login = try #require(Login(site: site, username: name))
        // One read: Kelp may remove the login between a look at the list and a read of its password.
        return try await passwords.saved().first { $0.login == login }?.password
    }
    @discardableResult func js(_ script: String, in world: WKContentWorld = .page) async throws -> Any? {
        try await tab.web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: world)
    }
    func value(_ id: String) async throws -> String? {
        try await js("return document.getElementById('\(id)').value") as? String
    }

    /// As the user's click in a field: the page's script is asked for what it would do with one.
    func click(_ id: String) async throws -> Bool {
        try await js("return __kelpLogins.offer(document.getElementById('\(id)'))", in: BrowserTab.world) as? Bool
            == true
    }
    /// As the user's press of the form's button.
    func send(_ values: [String: String]) async throws {
        for (id, value) in values { try await js("document.getElementById('\(id)').value = '\(value)'") }
        try await js("__kelpLogins.sent(document.forms[0])", in: BrowserTab.world)
        try #require(try await waitFor { tab.logins.sent != nil })
    }
    func offered() async throws -> LoginList {
        try #require(try await waitFor { tab.logins.list != nil })
        return try #require(tab.logins.list)
    }
    /// The user signs in, and the site takes it.
    func signIn(_ name: String, _ password: String) async throws {
        try await send(["who": name, "pw": password])
        tab.logins.took()
    }
    func asked() async throws -> SavePasswordCard {
        try #require(try await waitFor { card != nil })
        return try #require(card)
    }
    func isNever() async throws -> Bool {
        try await passwords.offer(for: .init(origin: site, name: "nobody", password: "x")) == nil
    }
    /// The user's Bitwarden with `items`, closed. A stand-in answers for its tool.
    func connectBitwarden(_ items: [JSONValue]) throws -> (Bitwarden, BitwardenTool) {
        let bitwarden = Bitwarden.of(tab.app)
        let tool = try standIn(["items.json": String(decoding: JSONEncoder().encode(items), as: UTF8.self)])
        (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
        return (bitwarden, tool)
    }
    var card: SavePasswordCard? {
        tab.logins.card?.allSubviews(of: NSHostingView<SavePasswordCard>.self).first?.rootView
    }
}

/// The accounts of a list, each with where it is.
@MainActor private func rows(_ list: LoginList) -> [String] {
    list.choices.rows.compactMap { row in
        switch row {
        case .account(let entry): "\(entry.login.username): Kelp"
        case .theirs(let one): "\(one.login.username): \(one.manager)"
        case .unlock(let manager): "unlock \(manager)"
        case .strong, .all: nil
        }
    }
}

/// Types a master password in a card, and presses Return.
@MainActor private func type(_ password: String, in card: NSView) async throws {
    try #require(try await waitFor { typed(in: card) != nil })   // SwiftUI draws it a moment after the card came
    let field = try #require(card.allSubviews(of: NSSecureTextField.self).first)
    let window = try #require(field.window)
    window.makeFirstResponder(field)
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.insertText(password, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
}
@MainActor private func typed(in card: NSView) -> String? {
    card.allSubviews(of: NSSecureTextField.self).first?.stringValue
}

private let signIn = """
    <form action='/session'><label>Email <input id='who'></label>
    <input id='pw' type='password' autocomplete='current-password'><button>Log in</button></form>
    """
/// A search above, a newsletter below, and a sign-in between them without a `<form>`.
private let looseSignIn = """
    <header><input id='q' type='search'><button>Search</button></header>
    <div id='card'><h2>Log in</h2><div><label>Email <input id='who'></label></div>
    <div><input id='pw' type='password'><button id='eye' aria-label='Show password'></button></div>
    <button id='forgot'>Forgot password?</button><div id='go' role='button'>Log in</div></div>
    <footer><input id='news' type='email'><button id='sub'>Subscribe</button></footer>
    """
private let signUp = """
    <form action='/join'><label>Email <input id='who'></label><input id='pw' type='password'>
    <input id='again' type='password'><button>Create account</button></form>
    """
private let change = """
    <form action='/password'><label>Current password <input id='old' type='password'></label>
    <label>New password <input id='pw' type='password'></label>
    <label>Repeat it <input id='again' type='password'></label>
    <button>Change</button></form>
    """

extension OneAtATime {
    @Test(.timeLimit(minutes: 1)) func aClickInALoginFieldListsItsSitesAccounts() async throws {
        try await withPage(signIn) { page in
            #expect(try await page.click("who"))   // nothing saved here: no list
            // Once the Keychain answered: a list asked for before the save could find what it saved.
            #expect(try await waitFor { page.tab.logins.answered == 1 })
            try await page.save("ada", "one")
            try await page.save("ben", "two")
            #expect(page.tab.logins.list == nil)
            #expect(try await page.click("pw"))
            let list = try await page.offered()
            #expect(list.isShown && list.choices.rows.count == 3)
            #expect(list.take(125) && list.choices.chosen == 1)   // ↓
            #expect(try await page.value("pw") == "")   // nothing goes in until a pick
            #expect(list.take(36))   // Return
            try #require(try await waitFor { try await page.value("pw") == "two" })
            #expect(try await page.value("who") == "ben")
            #expect(!list.isShown && page.tab.usedSavedPassword)
            // Ben was used last, so he comes first the next time.
            let ben = try #require(Login(site: page.site, username: "ben"))
            try #require(
                try await waitFor { try await page.passwords.entries().first { $0.login == ben }?.used != nil })
            #expect(try await page.click("who"))
            if case .account(let first) = try await page.offered().choices.rows[0] { #expect(first.login == ben) }
        }
    }

    /// An account of the user's Bitwarden is in the list before Kelp's, is typed from there, and isn't offered to Kelp
    /// once the site took it. The list doesn't sync, which can wait for the network.
    @Test(.timeLimit(minutes: 1)) func aConnectedManagersAccountsAreInTheList() async throws {
        try await withPage(signIn) { page in
            let app = page.tab.app, bitwarden = Bitwarden.of(app)
            app.part { ChromiumLogins.All(app) }.browsers = []
            let kept = ["robin", "ada"].map { bitwardenItem($0, [page.site], "from bitwarden") }
            let tool = try standIn(["items.json": String(decoding: JSONEncoder().encode(kept), as: UTF8.self)])
            defer { drop(tool) }
            (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
            try await page.save("ada", "one")
            // Locked: it can't say what it has, so the list offers to unlock it.
            #expect(try await page.click("who"))
            let locked = try await page.offered()
            #expect(rows(locked) == ["ada: Kelp", "unlock Bitwarden"])
            #expect(locked.take(125) && locked.take(36))   // ↓ Return
            let card = try #require(page.tab.logins.unlocking)
            #expect(card.isShown && !locked.isShown && !bitwarden.isOpen)
            let ask = try #require(card.contentViewController?.view)
            // A wrong password stays on the card, and the right one brings the list back by itself.
            try await type("wrong", in: ask)
            #expect(try await waitFor { typed(in: ask) == "" })
            #expect(card.isShown && !bitwarden.isOpen && page.tab.logins.list == nil)
            try await type("made-up master", in: ask)
            let list = try await page.offered()
            #expect(!card.isShown && page.tab.logins.unlocking == nil)
            #expect(rows(list) == ["robin: Bitwarden", "ada: Kelp"])   // Ada is in both
            let synced = tool.folder.appendingPathComponent("synced").path
            #expect(!FileManager.default.fileExists(atPath: synced))
            #expect(list.take(36))   // Return
            try #require(try await waitFor { try await page.value("pw") == "from bitwarden" })
            #expect(FileManager.default.fileExists(atPath: synced))   // the password is today's
            #expect(try await page.value("who") == "robin")
            #expect(page.tab.usedSavedPassword)
            try await page.send(["who": "robin", "pw": "from bitwarden"])
            page.tab.logins.took()
            #expect(try await waitFor { !page.tab.logins.holds })
            #expect(page.tab.logins.card == nil)
            // One they typed themselves is asked about as ever.
            try await page.send(["who": "sam", "pw": "typed"])
            page.tab.logins.took()
            #expect(try await waitFor { page.card != nil })
        }
    }

    /// With Bitwarden connected, new passwords go there, unlocked on the card when it is closed. Kelp forgets its copy
    /// once Bitwarden has the password.
    @Test(.timeLimit(minutes: 1)) func aNewPasswordGoesToTheConnectedBitwarden() async throws {
        try await withPage(signIn) { page in
            let (bitwarden, tool) = try page.connectBitwarden([bitwardenItem("cleo", ["https://other.example"], "x")])
            defer { drop(tool) }
            try await page.signIn("ada", "one")
            var card = try await page.asked()
            #expect(card.isNew && card.manager?.name == "Bitwarden" && !bitwarden.isOpen)
            let view = try #require(page.tab.logins.card)
            try await type("wrong", in: view)
            #expect(try await waitFor { typed(in: view) == "" })
            #expect(page.card != nil && !bitwarden.isOpen)
            #expect(try await page.saved("ada") == nil)   // not before the answer
            try await type("made-up master", in: view)
            #expect(try await waitFor { try bitwardensOwn(tool) == ["cleo: x", "ada: one"] })
            #expect(try await waitFor { try await page.saved("ada") == nil && page.card == nil })

            // Open, the card has no field.
            try await page.signIn("ben", "two")
            card = try await page.asked()
            #expect(card.isNew && page.tab.logins.card.flatMap(typed) == nil)
            card.answer(.save)
            #expect(try await waitFor { try bitwardensOwn(tool).last == "ben: two" })
            // What it has isn't asked about, and one that changed is updated where it is.
            try await page.signIn("ada", "one")
            #expect(try await waitFor { !page.tab.logins.holds })
            #expect(page.card == nil)
            try await page.signIn("ada", "new")
            card = try await page.asked()
            #expect(!card.isNew && card.manager != nil)
            card.answer(.save)
            #expect(try await waitFor { try bitwardensOwn(tool) == ["cleo: x", "ada: new", "ben: two"] })
            #expect(try bitwardensOwn(tool, "Made by agents").isEmpty)

            // One of Kelp's stays Kelp's, and Never Here holds for both.
            try await page.save("dora", "old")
            try await page.signIn("dora", "new")
            card = try await page.asked()
            #expect(!card.isNew && card.manager == nil)
            card.answer(.notNow)
            try await page.signIn("eve", "five")
            try await page.asked().answer(.never)
            #expect(try await waitFor { try await page.isNever() })
            try await page.signIn("eve", "five")
            #expect(try await waitFor { !page.tab.logins.holds })
            #expect(page.card == nil)
            #expect(try bitwardensOwn(tool).count == 3)
        }
    }

    /// Without a network Bitwarden takes nothing: Kelp keeps the password and tries again. One it refuses for good stays
    /// in Kelp, as all that wait do once the user disconnects it.
    @Test(.timeLimit(minutes: 1)) func aPasswordStaysInKelpUntilBitwardenTakesIt() async throws {
        try await withPage(signIn) { page in
            let (bitwarden, tool) = try page.connectBitwarden([])
            defer { drop(tool) }
            let offline = tool.folder.appendingPathComponent("offline")
            @MainActor func waits(_ name: String) async throws -> Bool {
                try await page.passwords.entries().contains {
                    $0.login.username == name && $0.login.origin == page.site && $0.waits == "Bitwarden"
                }
            }
            @MainActor func save(_ name: String) async throws {
                try await page.signIn(name, "one")
                try await page.asked().answer(.save)
            }
            bitwarden.patience = .milliseconds(50)
            try await bitwarden.unlock("made-up master")
            try Data().write(to: offline)
            try await save("ada")
            #expect(try await waitFor { try await waits("ada") })
            await bitwarden.moving?.value
            #expect(try await page.saved("ada") == "one" && bitwarden.isOpen)
            #expect(try bitwardensOwn(tool).isEmpty)
            let slow = tool.folder.appendingPathComponent("slow")
            try Data().write(to: slow)
            try FileManager.default.removeItem(at: offline)
            for _ in 0..<2 { bitwarden.moveIn() }   // at once, as an unlock and a save can be: it is saved once
            #expect(try await waitFor { try await page.saved("ada") == nil })
            await bitwarden.moving?.value
            try FileManager.default.removeItem(at: slow)
            #expect(try bitwardensOwn(tool) == ["ada: one"])

            let refuses = tool.folder.appendingPathComponent("refuses")
            try Data().write(to: refuses)
            try await save("ben")
            #expect(try await waitFor { try await !waits("ben") })
            #expect(try await page.saved("ben") == "one")
            try FileManager.default.removeItem(at: refuses)

            try Data().write(to: offline)
            try await save("cleo")
            #expect(try await waitFor { try await waits("cleo") })
            try await bitwarden.disconnect()
            #expect(try await !waits("cleo"))
            #expect(try await page.saved("cleo") == "one")
            #expect(try bitwardensOwn(tool) == ["ada: one"])
        }
    }

    /// A password Kelp made is saved in Kelp at once, and goes to Bitwarden when the site took it: unasked while
    /// Bitwarden is open and has no such login. One the site refused stays in Kelp.
    @Test(.timeLimit(minutes: 1), arguments: ["open", "has it", "locked", "refused"])
    func aStrongPasswordGoesToBitwardenOnceTheSiteTookIt(bitwarden state: String) async throws {
        try await withPage(signUp) { page in
            let theirs = bitwardenItem("ada", [page.site], "old", ["id": "1"])
            let (bitwarden, tool) = try page.connectBitwarden(state == "has it" ? [theirs] : [])
            defer { drop(tool) }
            if state != "locked" { try await bitwarden.unlock("made-up master") }
            try await page.js("document.getElementById('who').value = 'ada'")
            #expect(try await page.click("pw"))
            _ = try await page.offered().take(36)
            #expect(try await waitFor { try await page.saved("ada") != nil })
            let made = try #require(try await page.saved("ada")), before = try bitwardensOwn(tool)
            try await page.send([:])
            #expect(try bitwardensOwn(tool) == before)
            guard state != "refused" else {
                try await page.load(signUp)   // the site asks again
                #expect(try await waitFor { !page.tab.logins.holds })
                await bitwarden.moving?.value
                #expect(try await page.saved("ada") == made && page.card == nil)
                return #expect(try bitwardensOwn(tool).isEmpty)
            }
            try await page.load("<p>Welcome</p>", path: "/home")
            if state != "open" {
                let card = try await page.asked()
                #expect(card.isNew == (state == "locked"))
                #expect(try bitwardensOwn(tool) == before)
                if state == "locked" {
                    try await type("made-up master", in: try #require(page.tab.logins.card))
                } else {
                    card.answer(.save)
                }
            }
            #expect(try await waitFor { try await page.saved("ada") == nil })
            #expect(try bitwardensOwn(tool) == ["ada: \(made)"])
        }
    }

    /// 1Password asks the user in its own window, so its row brings no card of Kelp's. While it is open its accounts
    /// are listed from what Kelp read then: a click in a field never makes it ask.
    @Test(.timeLimit(minutes: 1)) func onePasswordOpensFromTheList() async throws {
        try await withPage(signIn) { page in
            let app = page.tab.app, onePassword = OnePassword.of(app)
            app.part { ChromiumLogins.All(app) }.browsers = []
            let kept = onePasswordItem("a1", "robin", [page.site], "from 1password")
            let tool = try onePasswordStandIn([
                "items.json": String(decoding: JSONEncoder().encode([kept]), as: UTF8.self),
                "fail": "authorization prompt dismissed"
            ])
            defer { drop(tool) }
            (onePassword.tool, onePassword.connected) = (tool, .init(id: "my", name: "robin@example.com"))
            #expect(try await page.click("who"))
            let closed = try await page.offered()
            #expect(rows(closed) == ["unlock 1Password"])
            #expect(closed.take(36))   // Return
            #expect(try await waitFor { heard(tool).contains { $0.hasPrefix("item list") } })
            #expect(page.tab.logins.unlocking == nil && page.tab.logins.list == nil && !onePassword.isOpen)
            try tell(tool, "fail", nil)
            try await onePassword.unlock("")
            let before = heard(tool)
            #expect(try await page.click("who"))
            let list = try await page.offered()
            #expect(rows(list) == ["robin: 1Password"] && heard(tool) == before)
            #expect(list.take(36))   // Return
            try #require(try await waitFor { try await page.value("pw") == "from 1password" })
            #expect(try await page.value("who") == "robin")
            // New ones stay in Kelp, which only reads 1Password.
            try await page.signIn("ada", "one")
            let card = try await page.asked()
            #expect(card.isNew && card.manager == nil)
            card.answer(.notNow)
            // Locked in 1Password itself since: the next read finds out, and the list offers to unlock it again.
            try tell(tool, "fail", "authorization prompt dismissed")
            await #expect(throws: OnePasswordTool.Failure.refused) { try await onePassword.unlock("") }
            #expect(!onePassword.isOpen)
        }
    }

    /// With a manager's extension on, its accounts are the extension's to show.
    @Test(.timeLimit(minutes: 1), arguments: ["Bitwarden", "1Password"], [true, false])
    func aManagersExtensionShowsItsOwnAccounts(manager: String, isOn: Bool) async throws {
        guard #available(macOS 15.4, *) else { return }
        let app = AppModel()
        app.part { ChromiumLogins.All(app) }.browsers = []
        Bitwarden.of(app).account = "robin@example.com"
        OnePassword.of(app).connected = .init(id: "my", name: "robin@example.com")
        let both = ["Bitwarden", "1Password"]
        #expect(LoginSources.inTabs(app).map(\.name) == both)
        WebExtensions.of(app).added = [
            AddedExtension(id: "7E57-VAULT", name: manager + " – Password Manager", path: "/nowhere", on: isOn)
        ]
        #expect(LoginSources.inTabs(app).map(\.name) == (isOn ? both.filter { $0 != manager } : both))
        #expect(LoginSources.connected(app).map(\.name) == both)   // agents have it all the same
    }

    /// The list opens for a person's click, and closes at any key that isn't its own, which the page gets.
    @Test(.timeLimit(minutes: 1)) func onlyAPersonOpensTheLoginList() async throws {
        try await withPage(signIn) { page in
            try await page.save("ada", "one")
            try await page.js(
                """
                const pw = document.getElementById('pw');
                pw.focus(); pw.click(); pw.dispatchEvent(new MouseEvent('click', {bubbles: true}));
                pw.dispatchEvent(new KeyboardEvent('keydown', {key: 'ArrowDown', bubbles: true}));
                """)
            #expect(try await page.js("return __kelpLogins.at === null", in: BrowserTab.world) as? Bool == true)
            let box = try #require(
                try await page.js(
                    "const b = document.getElementById('pw').getBoundingClientRect(); return [b.x + 5, b.y + 5]")
                    as? [Double])
            let point = page.tab.web.convert(NSPoint(x: box[0], y: box[1]), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    ))
                if type == .leftMouseDown {
                    page.tab.web.mouseDown(with: event)
                } else {
                    page.tab.web.mouseUp(with: event)
                }
            }
            let list = try await page.offered()
            #expect(!list.take(0) && !list.isShown)   // "a"
        }
    }

    @Test(.timeLimit(minutes: 1)) func loginFieldsAreToldApart() async throws {
        try await withPage(signIn) { page in
            try await page.save("ada", "one")
            let cases: [(String, String, String?)] = [
                (signIn, "who", "ada"), (signUp, "who", nil), (signUp, "pw", "strong"), (signUp, "again", "strong"),
                (change, "old", nil), (change, "pw", "strong"),
                ("<form><input id=q name=search></form>", "q", nil),
                ("<form><input id=u autocomplete=username><button>Next</button></form>", "u", "ada"),
                (
                    "<form><input id=u type=email><input id=p type=password autocomplete=new-password></form>", "p",
                    "strong"
                ),
                ("<form><input id=p type=password autocomplete=new-password maxlength=12></form>", "p", nil),
                ("<form action='https://other.example.test/'><input id=p type=password></form>", "p", nil),
                ("<form style='opacity:0'><input id=p type=password></form>", "p", nil),
                // Without a <form>: the fields that share a box with the button that sends them.
                (looseSignIn, "who", "ada"), (looseSignIn, "pw", "ada"), (looseSignIn, "q", nil),
                (looseSignIn, "news", nil),
                ("<div><input id=u autocomplete=username><button type=button>Next</button></div>", "u", "ada"),
                (
                    "<div><input id=e type=email><input id=p type=password><button type=button>Create account</button></div>",
                    "p",
                    "strong"
                ),
                ("<div><input id=p type=password></div>", "p", nil),
                ("<div><input id=p type=password><button>Show</button></div>", "p", nil),
                ("<div style='opacity:0'><input id=p type=password><button>Log in</button></div>", "p", nil)
            ]
            for (html, field, shows) in cases {
                try await page.load(html)
                #expect(try await page.click(field) == (shows != nil), "\(field) in \(html)")
                guard let shows else { continue }
                let row = try #require(try await page.offered().choices.rows.first)
                if case .account(let entry) = row {
                    #expect(entry.login.username == shows)
                } else {
                    #expect(shows == "strong")
                }
                page.tab.logins.closeList()
            }
        }
    }

    /// A page could have the user double-click where the list comes.
    @Test(.timeLimit(minutes: 1)) func aClickTheMomentTheListOpensPicksNothing() async throws {
        try await withPage(signIn) { page in
            try await page.save("ada", "one")
            _ = try await page.click("pw")
            let list = try await page.offered(), row = list.choices.rows[0]
            list.click(row)
            #expect(list.isShown)
            list.click(row, at: .now + LoginList.tooSoon)
            try #require(try await waitFor { try await page.value("pw") == "one" })
        }
    }

    @Test(.timeLimit(minutes: 1)) func aNewPasswordIsOfferedOnceTheSiteTookIt() async throws {
        try await withPage(signIn) { page in
            try await page.send(["who": "ada", "pw": "wrong"])
            try await page.load(signIn)   // the site asks again
            try #require(try await waitFor { !page.tab.logins.holds })   // forgotten, and no card came
            let signIns = { try await page.passwords.signIns().filter { $0.origin == page.site }.map(\.name) }
            #expect(try await signIns() == [])
            try await page.send(["who": "ada", "pw": "one"])
            try await page.load("<h1>Hi, Ada</h1>", path: "/home")
            try #require(try await waitFor { page.card != nil })
            let card = try #require(page.card)
            #expect(card.isNew && card.login.username == "ada")
            #expect(try await page.saved("ada") == nil)   // not before the answer
            #expect(try await waitFor { try await signIns() == ["ada"] })   // whatever the answer
            card.answer(.save)
            try #require(try await waitFor { try await page.saved("ada") == "one" })
            #expect(page.card == nil && !page.tab.logins.holds)
        }
    }

    /// A page that signs in without loading another one: its form goes.
    @Test(.timeLimit(minutes: 1)) func aChangedPasswordIsOfferedAsAnUpdate() async throws {
        try await withPage(signIn) { page in
            try await page.save("ada", "old")
            try await page.send(["who": "ada", "pw": "new"])
            try await page.js("document.body.innerHTML = '<h1>Hi, Ada</h1>'")
            try #require(try await waitFor { page.card != nil })
            #expect(page.card?.isNew == false)
            #expect(try await page.saved("ada") == "old")
            page.card?.answer(.notNow)
            #expect(page.card == nil)
            #expect(try await page.saved("ada") == "old")
        }
    }

    /// A page whose own script signs in, with no form around the fields. Its other buttons send nothing.
    @Test(.timeLimit(minutes: 1)) func fieldsWithoutAFormAreSavedAndFilledToo() async throws {
        try await withPage(looseSignIn) { page in
            try await page.js(
                "who.value = 'ada'; pw.value = 'one'; q.value = 'coffee'; news.value = 'ben@example.test'")
            for button in ["eye", "forgot", "sub"] {
                try await page.js("__kelpLogins.pressed(document.getElementById('\(button)'))", in: BrowserTab.world)
            }
            #expect(page.tab.logins.sent == nil)
            try await page.js("__kelpLogins.pressed(document.getElementById('go'))", in: BrowserTab.world)
            try #require(try await waitFor { page.tab.logins.sent != nil })
            #expect(page.tab.logins.sent?.name == "ada" && page.tab.logins.sent?.password == "one")
            try await page.js("card.innerHTML = '<h1>Hi, Ada</h1>'")
            try #require(try await waitFor { page.card != nil })
            page.card?.answer(.save)
            try #require(try await waitFor { try await page.saved("ada") == "one" })
            // It comes back the next time, into these fields alone.
            try await page.load(looseSignIn)
            #expect(try await page.click("pw"))
            _ = try await page.offered().take(36)   // Return
            try #require(try await waitFor { try await page.value("pw") == "one" })
            #expect(try await page.value("who") == "ada")
            #expect(try await page.value("q") == "")
            #expect(try await page.value("news") == "")
            // The password alone, as a site's second step asks: the newsletter's field isn't its username.
            try await page.load(
                "<div><input id=pw type=password><button>Log in</button></div>"
                    + "<footer><input id=news type=email><button>Subscribe</button></footer>")
            #expect(try await page.click("pw"))
            _ = try await page.offered().take(36)   // Return
            try #require(try await waitFor { try await page.value("pw") == "one" })
            #expect(try await page.value("news") == "")
        }
    }

    /// The username comes on a page before the password's, as on many big sites.
    @Test(.timeLimit(minutes: 1)) func aUsernameFromThePageBeforeIsKept() async throws {
        let next = "<form><input id='pw' type='password'><button>Log in</button></form>"
        try await withPage(next) { page in
            page.tab.logins.heard(["name": "ada"], from: page.site)
            try await page.send(["pw": "one"])
            #expect(page.tab.logins.sent?.name == "ada")
        }
    }

    @Test(.timeLimit(minutes: 1)) func aStrongPasswordIsSavedUnderTheNameOfTheForm() async throws {
        try await withPage(signUp) { page in
            try await page.js("document.getElementById('who').value = 'adda'")
            #expect(try await page.click("pw"))
            _ = try await page.offered().take(36)
            try #require(try await waitFor { try await page.saved("adda") != nil })
            let made = try #require(try await page.value("pw"))
            #expect(made.count == BrowserPasswords.strongLength)
            #expect(try await page.value("again") == made)
            #expect(try await page.saved("adda") == made)
            // The name is put right before the form is sent.
            try await page.send(["who": "ada"])
            try #require(try await waitFor { try await page.saved("ada") == made })
            #expect(try await waitFor { try await page.saved("adda") == nil })   // goes once the new one is there
        }
    }

    /// The password made for one account stays that account's, whoever signs in next in the tab.
    @Test(.timeLimit(minutes: 1), arguments: ["sent", "left", "in the same document"])
    func aStrongPasswordStaysWithItsAccount(_ how: String) async throws {
        try await withPage(signUp) { page in
            try await page.js("document.getElementById('who').value = 'ada'")
            #expect(try await page.click("pw"))
            _ = try await page.offered().take(36)
            try #require(try await waitFor { try await page.saved("ada") != nil })
            if how == "in the same document" {
                try await page.js("document.body.innerHTML = `\(signIn)`")
            } else {
                if how == "sent" { try await page.send([:]) }
                try await page.load(signIn)
                try #require(try await waitFor { !page.tab.logins.holds })
            }
            // The user types another name in the sign-in form.
            page.tab.logins.heard(["name": "ben", "here": false], from: page.site)
            try await page.send(["who": "ben", "pw": "two"])
            try await page.load("<h1>Hi, Ben</h1>", path: "/home")
            try #require(try await waitFor { page.card != nil })
            #expect(page.card?.login.username == "ben")
            #expect(try await page.saved("ada") != nil)
            #expect(try await page.saved("ben") == nil)
        }
    }

    @Test(.timeLimit(minutes: 1)) func aStrongPasswordDoesNotReplaceASavedOneAtOnce() async throws {
        try await withPage(signUp) { page in
            try await page.save("ada", "old")
            try await page.js("document.getElementById('who').value = 'ada'")
            #expect(try await page.click("pw"))
            _ = try await page.offered().take(36)
            try #require(try await waitFor { page.tab.logins.made?.login != nil })
            // Asks once more, so the change above is through.
            try await page.passwords.setUndecided(.ask)
            #expect(try await page.saved("ada") == "old")
            try await page.send([:])
            try await page.load("<p>Welcome back</p>", path: "/home")
            try #require(try await waitFor { page.card != nil })
            #expect(page.card?.isNew == false)
        }
    }

    /// Until the site took the new password, the saved one is the one that works.
    @Test(.timeLimit(minutes: 1)) func aStrongPasswordForASavedLoginWaitsForTheSite() async throws {
        try await withPage(change) { page in
            try await page.save("ada", "old")
            #expect(try await page.click("pw"))
            _ = try await page.offered().take(36)
            try #require(try await waitFor { try await page.value("pw")?.isEmpty == false })
            let made = try #require(try await page.value("pw"))
            #expect(try await page.value("old") == "")
            #expect(try await page.saved("ada") == "old")
            try await page.send(["old": "old"])
            try await page.load("<p>Password changed</p>", path: "/settings")
            try #require(try await waitFor { page.card != nil })
            #expect(page.card?.isNew == false && page.card?.login.username == "ada")
            page.card?.answer(.save)
            try #require(try await waitFor { try await page.saved("ada") == made })
        }
    }

    /// Nothing typed in a page an agent drives is kept, and no list opens there.
    @Test(.timeLimit(minutes: 1)) func aPageAnAgentHadOffersNoPasswords() async throws {
        try await withPage(signIn) { page in
            try await page.save("ada", "one")
            page.tab.giving.hadAgent = true
            let asked = page.tab.logins.asked
            _ = try await page.click("pw")
            page.tab.logins.heard(["sent": true, "name": "ben", "password": "two"], from: page.site)
            #expect(page.tab.logins.asked == asked && page.tab.logins.sent == nil)
        }
    }
}
