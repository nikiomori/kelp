import Core
import Foundation
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import KelpKit

/// Which of Bitwarden's logins Kelp may type on a page: those saved for its site, over https, that don't want the
/// master password each time.
@Test(arguments: [
    ("https://shop.example", ["https://shop.example/login"], true),
    ("https://admin.shop.example", ["https://shop.example"], true), ("https://shop.example", ["shop.example"], true),
    ("https://shop.example", ["https://other.example", "https://shop.example"], true),
    ("https://shop.example", ["https://evil-shop.example"], false),
    ("https://shop.example", ["http://shop.example"], false),
    ("http://localhost:3000", ["http://localhost:3000"], false),
    ("https://a.vercel.app", ["https://b.vercel.app"], false),
    ("https://shop.example", ["androidapp://shop.example"], false),
    ("https://shop.example", [], false)
])
func bitwardensLoginsAreForTheirOwnSite(page: String, saved: [String], usable: Bool) {
    #expect(
        Bitwarden.usable([bitwardenItem("robin", saved)], at: page).map(\.login.username) == (usable ? ["robin"] : []))
}

func bitwardenItem(
    _ user: String?, _ uris: [String], _ password: String? = "secret", _ more: [String: JSONValue] = [:],
    code: String? = nil
) -> JSONValue {
    .object(
        [
            "login": .object([
                "username": user.map(JSONValue.string) ?? .null, "password": password.map(JSONValue.string) ?? .null,
                "uris": .array(uris.map { .object(["uri": .string($0)]) }),
                "totp": code.map(JSONValue.string) ?? .null
            ])
        ].merging(more) { $1 })
}

@Test func someOfBitwardensLoginsAreLeftOut() {
    let here = ["https://shop.example"]
    let items = [
        bitwardenItem("guarded", here, "x", ["reprompt": 1]),
        bitwardenItem("gone", here, "x", ["deletedDate": "2026-01-01"]),
        bitwardenItem("masked", here, nil), bitwardenItem("empty", here, ""), bitwardenItem(nil, here),
        .object(["secureNote": .object([:])]),
        bitwardenItem("robin", ["https://shop.example"], "for the site"),
        bitwardenItem("robin", ["https://admin.shop.example"], "for this very address"), bitwardenItem("sam", here)
    ]
    let found = Bitwarden.usable(items, at: "https://admin.shop.example")
    #expect(found.map(\.login.username) == ["robin", "sam"])
    #expect(found.first?.password == "for this very address")
}

@Test func anAnswerIsReadOnceItIsWhole() throws {
    let whole = "HTTP/1.1 200 OK\r\nContent-Type: x\r\nContent-Length: 4\r\n\r\nabcd"
    #expect(try BitwardenLine.body(of: Data(whole.utf8)) == Data("abcd".utf8))
    for cut in [1, 5, 30] { #expect(try BitwardenLine.body(of: Data(whole.utf8.dropLast(cut))) == nil) }
    #expect(throws: BitwardenLine.Gone.self) { try BitwardenLine.body(of: Data("HTTP/1.1 200 OK\r\n\r\nab".utf8)) }
}

/// A master password goes to an https server only.
@Test(arguments: [
    ("vault.example.com", "https://vault.example.com"), (" https://vault.example.com ", "https://vault.example.com"),
    ("http://vault.example.com", nil), ("", nil)
])
func bitwardensServerIsAnHTTPSOne(typed: String, address: String?) {
    #expect(BitwardenSheet.address(.own, typed) == address)
    #expect(BitwardenSheet.address(.eu, typed) == "https://vault.bitwarden.eu")
}

/// Kelp runs the tool only as Bitwarden signed it: another program, signed or not, doesn't start.
@Test func onlyBitwardensOwnToolRuns() async throws {
    #expect(!BitwardenTool.isBitwardens(URL(fileURLWithPath: "/usr/bin/perl")))
    var tool = try standIn()
    defer { drop(tool) }
    tool.trusts = BitwardenTool.isBitwardens
    await #expect(throws: BitwardenTool.Untrusted.self) { try await tool.run(["lock"]) }
    await #expect(throws: BitwardenTool.Untrusted.self) { try await tool.serve() }
    #expect(heard(tool).isEmpty)
}

/// Signs in with the password and the code it asks for, opens, and closes by itself. Neither is on a command line, and
/// what goes wrong is said in Bitwarden's words.
@MainActor @Test(.timeLimit(minutes: 1)) func bitwardenConnectsOpensAndCloses() async throws {
    _ = testHome
    let app = AppModel(), bitwarden = Bitwarden(app), tool = try standIn(["wants-code": ""])
    defer { drop(tool) }
    bitwarden.tool = tool
    func connect(_ password: String, _ code: String?) async -> String? {
        do {
            try await bitwarden.connect(server: "https://v.example", email: "robin@example.com", password: password) {
                $0 == .code ? code : "asked \($0)"
            }
            return nil
        } catch is CancellationError { return "cancelled" } catch { return error.localizedDescription }
    }
    #expect(await connect("wrong", nil) == "Username or password is incorrect. Try again.")
    #expect(await connect(phrase, "1") == "Two-step token is invalid. Try again.")
    #expect(await connect(phrase, nil) == "cancelled")
    // Cancelled while the tool waits for something else, it is stopped too.
    let slow = Task { try await tool.run(["hang"]) }
    #expect(try await waitFor { heard(tool).contains { $0.hasPrefix("hang ") } })
    let pid = try #require(heard(tool).last.flatMap { $0.split(separator: " ").last }.flatMap { pid_t($0) })
    slow.cancel()
    await #expect(throws: CancellationError.self) { try await slow.value }
    #expect(try await waitFor { kill(pid, 0) != 0 })
    #expect(bitwarden.account == nil && !bitwarden.isOpen)
    #expect(await connect(phrase, "123456") == nil)
    #expect(bitwarden.account == "robin@example.com" && bitwarden.isOpen)
    #expect(
        heard(tool).contains("config server https://v.example") && heard(tool).contains("login robin@example.com --raw")
    )
    #expect(!heard(tool).joined().contains(phrase) && !heard(tool).joined().contains("123456"))

    bitwarden.lock()
    #expect(!bitwarden.isOpen)
    #expect(try await waitFor { heard(tool).last == "ended" })   // nothing is left running
    await #expect(throws: Bitwarden.Locked.self) { try await bitwarden.logins(at: "https://shop.example") }
    await #expect(throws: BitwardenLine.Said.self) { try await bitwarden.unlock("wrong") }
    #expect(!bitwarden.isOpen)

    bitwarden.idle = .milliseconds(50)
    try await bitwarden.unlock(phrase)
    #expect(try await waitFor { !bitwarden.isOpen })
    try await bitwarden.disconnect()
    #expect(bitwarden.account == nil && heard(tool).last == "logout")
}

extension OneAtATime {
    /// An agent signs in with a login of the user's Bitwarden. It is asked about step by step, the agent hears no
    /// account's name before the user allowed it, and the next time nobody is asked.
    @Test(.timeLimit(minutes: 1)) func anAgentSignsInFromTheUsersBitwarden() async throws {
        try await withSite("/login") { page in
            let app = page.app, bitwarden = Bitwarden.of(app), site = page.site.origin
            let tool = try standIn([
                "items.json": String(
                    decoding: JSONEncoder().encode([
                        bitwardenItem("ada", [site], "pa+ss wörd&1"), bitwardenItem("other", [site]),
                        bitwardenItem("far", ["https://x.example"])
                    ]), as: UTF8.self)
            ])
            defer { drop(tool) }
            bitwarden.tool = tool
            #expect(try await page.run(.login)["accounts"] == .array([]))   // no Bitwarden here: nothing to offer
            bitwarden.isInstalled = { true }
            #expect(try await page.run(.reload)["form"]?["manager"] == "Bitwarden")   // so the agent tries `login`
            #expect(!bitwarden.mayHelp(at: "http://localhost:3000"))
            func asked(_ answer: JSONValue, _ kind: PasswordAsk.Kind) -> JSONValue? {
                #expect(answer["ask"]?["kind"] == .string(kind.rawValue), "\(answer)")
                return answer["ask"]
            }
            let offer = try #require(try await asked(page.run(.login), .offer))
            bitwarden.account = "robin@example.com"
            let unlock = try #require(try await asked(page.run(.login, ["allowed": offer]), .unlock))
            let asks = app.part { LoginAsks() }
            #expect(await asks.asks["c1"]?.unlock("wrong") == "That isn’t your master password.")
            #expect(await asks.asks["c1"]?.unlock(phrase) == nil)
            let answer = try await page.run(.login, ["allowed": unlock])
            let pick = try #require(asked(answer, .pick))
            #expect(asks.asks["c1"]?.users == ["ada", "other"])
            #expect(!"\(answer)".contains("ada"))
            // An Allow that says no account, as a phone's would, signs nobody in.
            #expect(await page.refused(.login, ["allowed": pick]).contains("didn't say which account"))
            asks.asks["c1"]?.picked = "ada"
            let signedIn = try await page.run(.login, ["allowed": pick])
            #expect(signedIn["page"]?.string?.contains("Hi, ada") == true, "\(signedIn)")
            #expect(try await !page.finds("pa+ss wörd&1"))

            // The answer is kept in Kelp, the password isn't.
            let lent = try await page.passwords.lent().filter { $0.login.origin == site }
            #expect(lent.map(\.login.username) == ["ada"] && lent.first?.manager == "Bitwarden")
            #expect(lent.first?.user?.title == "Search ranking" && lent.first?.ruling == .use)
            #expect(try await page.passwords.entries().allSatisfy { $0.login.origin != site })
            let login = try #require(lent.first?.login)
            await #expect(throws: (any Error).self) { try await page.passwords.password(for: login) }

            try await page.run(.open, ["url": .string(site + "/login")])
            let listed = try await page.run(.login)
            #expect(listed["accounts"] == .array([.object(["user": "ada"])]) && listed["manager"] == "Bitwarden")
            #expect(try await page.run(.login, ["account": "ada"])["ask"] == nil)   // not asked again
            #expect(page.site.seen.last == "GET /home")

            // Asked for by its name, it asks about the one the user hasn't allowed yet.
            try await page.run(.open, ["url": .string(site + "/login")])
            let more = try #require(try await asked(page.run(.login, ["account": "bitwarden"]), .login))
            #expect(more["user"] == "other")
            // Closed, it asks to be opened. Hidden from agents, the login isn't there for them.
            bitwarden.lock()
            _ = try await asked(page.run(.login, ["account": "ada"]), .unlock)
            try await page.passwords.setTags([BrowserPasswords.Tag.hidden], for: login)
            #expect(await page.refused(.login, ["account": "ada"]).contains("No account ada"))
            try await page.passwords.remove(login)
            let left = try await page.passwords.lent().map(\.login)
            #expect(!left.contains(login))
        }
    }
}

extension OneAtATime {
    /// The code of a two-step login is typed for the agent as the site asks for it, and sent once. A site that asks for
    /// none signs in without it, and a code the site refuses is told as a wrong password is.
    @Test(.timeLimit(minutes: 1), arguments: ["field", "boxes", "loose", "late", "ada", "wrong"])
    func anAgentsSignInTypesTheTwoStepCode(account: String) async throws {
        try await withSite("/login") { page in
            let bitwarden = Bitwarden.of(page.app), site = page.site.origin
            let secret = account == "wrong" ? "MFRGGZDFMZTWQ2LK" : LoginSite.secret
            let kept = bitwardenItem(account, [site], account == "ada" ? "pa+ss wörd&1" : "x", code: secret)
            let tool = try standIn(["items.json": String(decoding: JSONEncoder().encode([kept]), as: UTF8.self)])
            defer { drop(tool) }
            (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
            try await bitwarden.unlock(phrase)
            let login = try #require(BrowserPasswords.Login(site: site, username: account))
            try await page.passwords.lend(login, from: bitwarden.name)
            if account == "wrong" {
                #expect(
                    await page.refused(.login, ["account": "wrong"]).contains("didn't take it. It says: Wrong code"))
            } else {
                let answer = try await page.run(.login, ["account": .string(account)])
                #expect(answer["page"]?.string?.contains("Hi, \(account)") == true, "\(answer) \(page.site.seen)")
            }
            #expect(page.site.seen.filter { $0 == "POST /code" }.count == (account == "ada" ? 0 : 1))
            try await page.passwords.remove(login)
        }
    }
}

private let phrase = "made-up master"

/// A folder with a program in the tool's place that asks, answers and serves as `bw` does, for the master password
/// `phrase`. `files` go beside it: `items.json` is the account's vault, `wants-code` makes it ask for 123456.
func standIn(_ files: [String: String] = [:]) throws -> BitwardenTool {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bw-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let tool = BitwardenTool(folder: folder, trusts: { _ in true })
    for (name, text) in files.merging([tool.program.lastPathComponent: script]) { $1 } {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.program.path)
    return tool
}
func drop(_ tool: BitwardenTool) { try? FileManager.default.removeItem(at: tool.folder) }
/// The commands it was started with, in order, and "ended" for each `serve` that is over.
private func heard(_ tool: BitwardenTool) -> [String] {
    ((try? String(contentsOf: tool.folder.appendingPathComponent("heard"), encoding: .utf8)) ?? "")
        .split(separator: "\n").map(String.init)
}

private let script = #"""
    #!/usr/bin/perl
    use strict;
    $| = 1;
    my $home = $ENV{BITWARDENCLI_APPDATA_DIR};
    sub note { open(my $f, '>>', "$home/heard"); print $f "@_\n"; close $f; }
    sub fail { print STDERR "\n\e[2K$_[0]\n"; exit 1; }
    sub ask { print STDERR "? $_[0] \e[37D\e[37C"; my $said = <STDIN>; chomp $said; return $said; }
    if ($ARGV[0] eq 'hang') { note('hang', $$); print STDERR "working"; sleep 60; }
    note(@ARGV);
    if ($ARGV[0] eq 'login') {
        my $said = ask('Master password: [input is hidden]');
        fail('Username or password is incorrect. Try again.') if $said ne 'made-up master';
        my $code = -e "$home/wants-code" ? ask('Two-step login code:') : '123456';
        fail('Two-step token is invalid. Try again.') if $code ne '123456';
    }
    exit 0 if $ARGV[0] ne 'serve';
    my $open = 0;
    open(my $out, '>&=', 0);
    $out->autoflush(1);
    while (my $line = <STDIN>) {
        my ($verb, $path) = split / /, $line;
        my $length = 0;
        while (my $head = <STDIN>) { last if $head eq "\r\n"; $length = $1 if $head =~ /^content-length: (\d+)/i; }
        my $body = '';
        read(STDIN, $body, $length) if $length;
        my $answer = '{"success":true,"data":null}';
        if ($path eq '/sync') { open(my $f, '>', "$home/synced"); close $f; }
        if ($path eq '/unlock') {
            $open = $body =~ /"made-up master"/;
            $answer = '{"success":false,"message":"Invalid master password."}' if !$open;
        } elsif ($path =~ m{^/list/object/items\?url=https%3A%2F%2F}) {
            my $items = '[]';
            if (open(my $f, '<', "$home/items.json")) { local $/; $items = <$f>; }
            $answer = $open ? qq({"success":true,"data":{"object":"list","data":$items}})
                : '{"success":false,"message":"Vault is locked."}';
        }
        print $out "HTTP/1.1 200 OK\r\nContent-Length: " . length($answer) . "\r\n\r\n$answer";
    }
    note('ended');
    """#
