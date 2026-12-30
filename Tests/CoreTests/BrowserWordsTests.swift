import Core
import Foundation
import Testing

/// What `kelp browser open` takes as typed: a local address is http, a bare host https, a URL as it is.
@Test func aBrowserAddressGetsItsScheme() {
    #expect(BrowserWords.address("localhost:3000") == "http://localhost:3000")
    #expect(BrowserWords.address("127.0.0.1:8080/x") == "http://127.0.0.1:8080/x")
    #expect(BrowserWords.address("example.com") == "https://example.com")
    #expect(
        BrowserWords.address("file:///tmp/a.html") == "file:///tmp/a.html"
            && BrowserWords.address("about:blank") == "about:blank")
    #expect(BrowserWords.address("preview:/tmp/a.html") == "preview:/tmp/a.html")   // a local page, as `kelp open` refuses it
}

/// A page on this Mac's loopback is the host's own when an agent there opens it, and a local one in the browser tab.
@Test func aLoopbackHostIsThisMachine() {
    let loopback = ["localhost", "LocalHost", "app.localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"]
    #expect(loopback.allSatisfy { BrowserWords.isLoopback(host: $0) })
    #expect(!["example.com", "localhost.example.com", "127.0.0.2", ""].contains { BrowserWords.isLoopback(host: $0) })
    #expect(!BrowserWords.isLoopback(host: nil))
}

/// An action's answer reads as one line, what came under it; a line from stdin splits into words as a shell would.
@Test func aBrowserAnswerIsALine() {
    let clicked: JSONValue = .object([
        "change": .string("page changed"), "element": .string(#"button "Check""#), "url": .string("http://x/"),
        "title": .string("X"), "new": .string(#"- text: "Invalid" [new]"#), "dialogs": .array([.string("alert \"Hi\"")])
    ])
    #expect(
        BrowserWords.text(.click, "e1", clicked)
            == "click e1 button \"Check\" → page changed\ndialog: alert \"Hi\"\n- text: \"Invalid\" [new]")
    let went: JSONValue = .object([
        "change": .string("new page"), "url": .string("http://x/two"), "title": .string("Two")
    ])
    #expect(BrowserWords.text(.click, "e3", went) == #"click e3 → new page "Two" http://x/two"#)
    let typed: JSONValue = .object(["shows": .string("+7 99"), "url": .string("u"), "title": .string("t")])
    #expect(BrowserWords.text(.type, "e5", typed) == #"type e5 → shows "+7 99""#)
    #expect(BrowserWords.text(.press, "Escape", .object([:])) == "press Escape → done")
    #expect(
        BrowserWords.text(.open, "", .object(["url": .string("u"), "title": .string("A \"b\"")]))
            == #"page "A \"b\"" u"#
    )
    #expect(BrowserWords.text(.snapshot, "", .string("- page")) == nil)
    #expect(BrowserWords.text(.eval, "", .object(["n": .int(1)])) == nil)   // eval's value, as the page gave it
    #expect(ShellQuote.words(#"type e3 "a b" 'c "d"' e\ f"#) == ["type", "e3", "a b", #"c "d""#, "e f"])
    #expect(ShellQuote.words("  drag e1   '#col'  ") == ["drag", "e1", "#col"])
    #expect(ShellQuote.words("open 9.41\u{202F}AM.png") == ["open", "9.41\u{202F}AM.png"])   // no space to a shell
}

/// A new page with a sign-in or sign-up form gets a line under its address that says what the agent signs in with.
@Test(
    arguments: [
        (["kind": "signIn", "accounts": 2], "sign-in form · 2 accounts you may use: kelp browser login"),
        (["kind": "signIn", "accounts": 1], "sign-in form · 1 account you may use: kelp browser login"),
        (
            ["kind": "signIn", "accounts": 0, "others": "Kelp or Bitwarden"],
            "sign-in form · none you may use yet: kelp browser login asks the user for theirs in Kelp or Bitwarden"
        ),
        (
            ["kind": "signIn", "accounts": 0],
            "sign-in form · no accounts here: kelp browser signup on its sign-up page, or kelp browser ask"
        ),
        (["kind": "signUp"], "sign-up form · kelp browser signup --user … --for … makes an account Kelp keeps"),
        (["kind": "other"], nil)
    ] as [([String: JSONValue], String?)])
func aPageWithALoginFormSaysSo(_ form: [String: JSONValue], _ line: String?) {
    let page =
        ["url": "http://localhost:3000/login", "title": "Sign in", "page": "- textbox \"Email\" [ref=e3]"]
        as [String: JSONValue]
    let opened = BrowserWords.text(.open, "", .object(page.merging(["form": .object(form)]) { $1 }))
    let head = #"page "Sign in" http://localhost:3000/login"#, body = #"- textbox "Email" [ref=e3]"#
    #expect(opened == ([head] + (line.map { [$0] } ?? []) + [body]).joined(separator: "\n"))
    let clicked = ["change": "new page", "form": .object(form)] as [String: JSONValue]
    let after = BrowserWords.text(.click, "e2", .object(page.merging(clicked) { $1 }))
    #expect(after?.split(separator: "\n").dropFirst().first.map(String.init) == line ?? body)
}

/// After the user signed the agent's page in, the agent's next answer starts with it.
@Test func theUsersSignInIsTheFirstLine() {
    let info: JSONValue = .object(["url": "https://shop.example/home", "title": "Home", "userSignedIn": "ada"])
    #expect(
        BrowserWords.text(.info, "", info)
            == "the user signed your page in as ada (its refs are new)\npage \"Home\" https://shop.example/home")
}

/// `kelp browser <action> …`: the words after the action become its parameters, flags wherever they stand. A path is
/// read where the agent is (its own `Files`), which on a host is the host's folder.
@Test func aBrowserActionsWordsBecomeItsParameters() throws {
    let here = BrowserWords.Files(
        path: {
            URL(fileURLWithPath: $0, relativeTo: URL(fileURLWithPath: "/srv/shop", isDirectory: true))
                .standardizedFileURL.path
        },
        read: { $0 == "/srv/shop/a.txt" ? Data("hi".utf8) : nil }, stdin: { "document.title" })
    let rows: [(BrowserAction, [String], [String: JSONValue])] = [
        (.open, ["localhost:3000", "--shared"], ["url": "http://localhost:3000", "shared": true]),
        (.open, ["example.com"], ["url": "https://example.com", "shared": false]),
        (.click, ["e2"], ["ref": "e2"]),
        (.press, ["Enter", "e3"], ["key": "Enter", "ref": "e3"]),
        (.drag, ["e1", ".list li"], ["ref": "e1", "onto": ".list li"]),
        (.scroll, [], ["to": "down"]),
        (.type, ["e4", "--submit", "hello", "world"], ["ref": "e4", "text": "hello world", "submit": true]),
        (.eval, ["1", "+", "2"], ["js": "1 + 2"]),
        (.screenshot, ["/tmp/a/../s.png"], ["path": "/tmp/s.png"]),
        (.record, ["stop"], ["stop": true]),
        (.wait, ["--text", "Done", "--timeout", "2.5"], ["text": "Done", "timeout": .double(2.5)]),
        (.network, ["--clear"], ["clear": true]),
        (.snapshot, ["--find", "Buy", "e5"], ["find": "Buy", "ref": "e5"]),
        (.dialog, ["accept", "my", "name"], ["answer": "accept", "text": "my name"]),
        (.viewport, ["390x844"], ["size": "390x844"]),
        (.back, [], [:]),
        (.login, [], [:]), (.login, ["sam@shop.example"], ["account": "sam@shop.example"]),
        (
            .signup, ["--for", "an empty cart", "--user", "buyer 1"],
            ["user": "buyer 1", "for": "an empty cart"]
        ),
        (.eval, ["-"], ["js": "document.title"]),
        (.screenshot, ["shots/s.png"], ["path": "/srv/shop/shots/s.png"]),
        (
            .upload, ["e1", "a.txt"],
            [
                "ref": "e1",
                "files": .array([
                    .object([
                        "name": "a.txt", "type": "text/plain", "data": .string(Data("hi".utf8).base64EncodedString())
                    ])
                ])
            ]
        )
    ]
    for (action, words, expected) in rows {
        var words = words
        #expect(try BrowserWords.params(action, &words, here) == expected, "\(action) \(words)")
    }
    for words in [[], ["buyer"], ["--user", "buyer"], ["--user", "", "--for", "x"]] {
        var words = words
        #expect(throws: BrowserWords.Wrong.self, "\(words)") { try BrowserWords.params(.signup, &words, here) }
    }
    var missing = ["e1", "gone.png"]
    #expect(throws: BrowserWords.Wrong("Can't read gone.png")) { try BrowserWords.params(.upload, &missing, here) }
}

/// A command's flag is taken out wherever it stands, the first one first; a flag with nothing after it stays.
@Test(
    arguments: [
        (["a", "--x", "1", "b"], "--x", "1", ["a", "b"]),
        (["--x", "1", "--x", "2"], "--x", "1", ["--x", "2"]),
        (["a", "--x"], "--x", nil, ["a", "--x"]),
        (["a"], "--x", nil, ["a"])
    ] as [([String], String, String?, [String])])
func aFlagTakesTheWordAfterIt(words: [String], name: String, value: String?, left: [String]) {
    var words = words
    #expect(words.take(after: name) == value)
    #expect(words == left)
}

@Test(
    arguments: [
        (["a", "--x", "b", "--x"], "--x", true, ["a", "b", "--x"]),
        (["a"], "--x", false, ["a"])
    ] as [([String], String, Bool, [String])])
func aSwitchIsTakenOnce(words: [String], name: String, found: Bool, left: [String]) {
    var words = words
    #expect(words.take(name) == found)
    #expect(words == left)
}

/// `kelp browser login` and `signup` as an agent reads them: the accounts by number, or where the sign-in led.
@Test(
    arguments: [
        (.login, ["site": "shop.example", "accounts": .array([])], "no accounts for shop.example"),
        (
            .login,
            [
                "site": "shop.example",
                "accounts": .array([.object(["user": "sam"]), .object(["user": "buyer", "for": "an empty cart"])])
            ], "accounts for shop.example:\n1 sam\n2 buyer (an empty cart)"
        ),
        (
            .login,
            ["site": "shop.example", "accounts": .array([.object(["user": "sam"])]), "others": "Kelp or Bitwarden"],
            "accounts for shop.example:\n1 sam\n"
                + "the user may have others in Kelp or Bitwarden: kelp browser login kelp asks them"
        ),
        (
            .login, ["site": "shop.example", "title": "Home", "url": "https://shop.example/", "page": "- text: Hi"],
            "signed in → page \"Home\" https://shop.example/\n- text: Hi"
        ),
        (
            .signup, ["site": "shop.example", "title": "Home", "url": "https://shop.example/"],
            "password made and saved for shop.example\nsigned in → page \"Home\" https://shop.example/"
        )
    ] as [(BrowserAction, [String: JSONValue], String)])
func aSignInIsSaidInLines(action: BrowserAction, answer: [String: JSONValue], lines: String) {
    #expect(BrowserWords.text(action, "", .object(answer)) == lines)
}
