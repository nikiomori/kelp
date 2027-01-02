import Core
import CorePasswords
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// What 1Password's tool prints of a login: the list has the name and the addresses, the item itself all of it.
@Test func aLoginIsReadAsOnePasswordsToolPrintsIt() throws {
    let secret = "otpauth://totp/shop:robin?secret=\(LoginSite.secret)&issuer=shop"
    let json = onePasswordItem(
        "a1", "robin", ["https://shop.example/login", "https://shop.example"], "pa+ss", code: secret)
    let item = try #require(OnePassword.item(json))
    #expect(item == .init(id: "a1", vault: "v1", addresses: item.addresses, username: "robin"))
    #expect(item.addresses == ["https://shop.example/login", "https://shop.example"])
    let saved = OnePassword.saved(json)
    #expect(saved.username == "robin" && saved.password == "pa+ss" && saved.addresses == item.addresses)
    #expect(saved.code == OneTimeCode(LoginSite.secret))
    #expect(OnePassword.item(onePasswordItem("a2", "—", [], "x"))?.username == nil)
    #expect(OnePassword.item(.object(["title": "no id"])) == nil)
    let bare = OnePassword.saved(.object(["id": "a3"]))
    #expect(bare.username == nil && bare.password == nil && bare.code == nil && bare.addresses.isEmpty)
}

/// The tool's own words, copied from version 2.44.0, and what Kelp makes of them.
@Test(arguments: [
    (
        "[ERROR] 2026/12/28 16:01:42 connecting to desktop app: 1Password CLI couldn't connect to the 1Password "
            + "desktop app. To fix this, update the 1Password app to the latest version and restart the app.",
        OnePasswordTool.Failure.unreachable
    ),
    ("cannot connect to 1Password app, make sure it is running", .unreachable),
    ("No accounts configured for use with 1Password CLI.\n\n - Turn on the 1Password desktop app", .unreachable),
    ("[ERROR] 2026/12/28 16:01:42 authorization prompt dismissed, please try again", .refused),
    ("[ERROR] 2026/12/28 16:01:42 authorization timeout", .refused),
    ("[ERROR] 2026/12/28 16:01:42 account is not signed in\nmore", .said("account is not signed in"))
])
func onePasswordsWordsAreUnderstood(words: String, failure: OnePasswordTool.Failure) {
    #expect(OnePasswordTool.Failure(words) == failure)
}

/// Kelp runs the tool only as its maker signed it.
@Test func onlyOnePasswordsOwnToolRuns() async throws {
    #expect(!OnePasswordTool.isSigned(URL(fileURLWithPath: "/usr/bin/perl")))
    var tool = try onePasswordStandIn()
    defer { drop(tool) }
    tool.trusts = OnePasswordTool.isSigned
    await #expect(throws: UntrustedTool.self) { try await tool.run(["account", "list"], within: 1) }
    #expect(heard(tool).isEmpty)
}

private struct FetchedTool: ManagerTool {
    static let maker = "Maker", team = "TEAM", packed = "tool"
    nonisolated(unsafe) static var download: URL?
    let folder: URL
    var program: URL { folder.appendingPathComponent("tool-1") }
    let trusts: @Sendable (URL) -> Bool = { (try? String(contentsOf: $0, encoding: .utf8)) == "signed" }
}

/// A manager's tool is kept once it is unpacked and its maker's. What went wrong is told as it was, and leaves nothing.
@Test(.timeLimit(minutes: 1)) func aManagersToolIsFetchedOnce() async throws {
    let site = try await LoginSite(secure: false)
    defer { site.stop() }
    FetchedTool.download = URL(string: site.origin + "/tool.zip")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tool-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = FetchedTool(folder: folder)
    func fetch(_ code: Int32, _ words: String) async -> String? {
        do {
            try await tool.fetch { _, into in
                try? FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
                try? Data(words.utf8).write(to: into.appendingPathComponent("tool"))
                return .init(code: code, stdout: "", stderr: "No space left on device", timedOut: false)
            }
            return nil
        } catch { return await AppModel.message(error) }
    }
    #expect(await fetch(1, "signed") == "No space left on device")
    #expect(await fetch(0, "changed") == UntrustedTool(maker: "Maker").errorDescription)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    #expect(await fetch(0, "signed") == nil)
    #expect(await fetch(1, "") == nil && site.seen.count == 3)   // it is there now
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["tool-1"])
}

extension OneAtATime {
    /// Connects the account the user picked, once 1Password let Kelp in, and is closed again after a time without use.
    /// 1Password knows who asks by the tool's session and the process below its leader, so the tool runs right under
    /// Kelp, one command at a time.
    @Test(.timeLimit(minutes: 1)) func onePasswordConnectsAndCloses() async throws {
        _ = testHome
        let app = AppModel(), onePassword = OnePassword(app),
            tool = try onePasswordStandIn(["fail": "authorization prompt dismissed"])
        defer { drop(tool) }
        onePassword.tool = tool
        await #expect(throws: OnePasswordTool.Failure.refused) { try await onePassword.accounts() }
        try tell(tool, "fail", nil)
        let accounts = try await onePassword.accounts()
        #expect(
            accounts.map(\.name) == ["robin@example.com · my.1password.com", "robin@example.com · work.1password.com"])

        try tell(tool, "fail", "authorization timeout")
        await #expect(throws: OnePasswordTool.Failure.refused) { try await onePassword.connect(accounts[1]) }
        #expect(!onePassword.isConnected && !onePassword.isOpen)
        try tell(tool, "fail", nil)
        onePassword.idle = .milliseconds(300)
        try await onePassword.connect(accounts[1])
        #expect(onePassword.isOpen && onePassword.account == accounts[1].name)
        #expect(try await waitFor { !onePassword.isOpen })
        #expect(onePassword.isConnected)

        async let one = onePassword.logins(at: "https://shop.example")
        async let other = onePassword.logins(at: "https://other.example")
        _ = try await (one, other)
        let said = heard(tool)
        #expect(said.filter { $0 == "overlap" }.isEmpty, "\(said)")
        #expect(said.contains("item list --categories Login --account work --format json --cache=false"))
        #expect(said.contains("under \(getpid()) session \(getsid(0)) home \(tool.folder.path) app true"), "\(said)")

        onePassword.disconnect()
        #expect(!onePassword.isConnected && !onePassword.isOpen)
        #expect(try await waitFor { heard(tool).contains("signout --account work --format json --cache=false") })
    }

    /// With a kelpd that Kelp itself started, 1Password would let in what agents run there, so Kelp doesn't ask it.
    @Test(.timeLimit(minutes: 1)) func onePasswordIsNotSharedWithWhatAgentsRun() async throws {
        _ = testHome
        let app = AppModel(), onePassword = OnePassword(app), tool = try onePasswordStandIn()
        defer { drop(tool) }
        (onePassword.tool, onePassword.isShared) = (tool, { true })
        await #expect(throws: OnePassword.Shared.self) { try await onePassword.accounts() }
        #expect(heard(tool).isEmpty)
    }

    /// An agent signs in with a login of the user's 1Password. While it is closed the agent's row asks to unlock it,
    /// with no field for a master password, as 1Password asks the user in its own window. A no there is told as one.
    @Test(.timeLimit(minutes: 1)) func anAgentSignsInFromTheUsersOnePassword() async throws {
        try await withSite("/login") { page in
            let onePassword = OnePassword.of(page.app), site = page.site.origin
            let tool = try onePasswordStandIn([
                "items.json": try text([
                    onePasswordItem("a1", "ada", [site + "/login"], "pa+ss wörd&1", code: LoginSite.secret),
                    onePasswordItem("a2", "far", ["https://other.example"], "x")
                ])
            ])
            defer { drop(tool) }
            onePassword.tool = tool
            #expect(try await page.run(.login)["others"] == nil)
            onePassword.isInstalled = { true }
            let offer = try await page.run(.login)
            #expect(offer["ask"]?["kind"] == "offer" && offer["ask"]?["manager"] == "1Password", "\(offer)")

            onePassword.connected = try await onePassword.accounts().first
            let closed = try await page.run(.login)
            #expect(closed["ask"]?["kind"] == "unlock" && closed["ask"]?["manager"] == "1Password", "\(closed)")
            #expect(!heard(tool).contains { $0.hasPrefix("item") })   // 1Password isn't asked before the user is
            let ask = try #require(page.app.part { LoginAsks() }.asks["c1"])
            #expect(ask.asksItself)
            try tell(tool, "fail", "authorization prompt dismissed")
            #expect(await ask.unlock("") == "1Password didn’t let Kelp in.")
            try tell(tool, "fail", nil)
            #expect(await ask.unlock("") == nil)
            let asked = try await page.run(.login, ["allowed": try #require(closed["ask"])])
            #expect(asked["ask"]?["kind"] == "login" && asked["ask"]?["user"] == "ada", "\(asked)")
            let answer = try await page.run(.login, ["allowed": try #require(asked["ask"])])
            #expect(answer["page"]?.string?.contains("Hi, ada") == true, "\(answer) \(page.site.seen)")
            #expect(!heard(tool).joined().contains("wörd") && !heard(tool).contains { $0.contains("get a2") })

            // The user locked 1Password itself since, and says no to it, or quit it.
            try await page.run(.open, ["url": .string(site + "/login")])
            for (words, told) in [
                ("authorization prompt dismissed", "didn't let Kelp into their 1Password"),
                ("connecting to desktop app: no", "Integrate with 1Password CLI")
            ] {
                try tell(tool, "fail", words)
                #expect(await page.refused(.login, ["account": "ada"]).contains(told))
                #expect(!onePassword.isOpen)
                try tell(tool, "fail", nil)
                try await onePassword.unlock("")
            }
            // Allowed once, so nobody is asked about it again.
            let again = try await page.run(.login, ["account": "ada"])
            #expect(again["page"]?.string?.contains("Hi, ada") == true, "\(again)")
            try await page.passwords.remove(try #require(BrowserPasswords.Login(site: site, username: "ada")))
        }
    }
}

private func text(_ items: [JSONValue]) throws -> String {
    String(decoding: try JSONEncoder().encode(items), as: UTF8.self)
}

/// A login as `op item get` prints it. The list's fields are in it too.
func onePasswordItem(_ id: String, _ user: String, _ urls: [String], _ password: String, code: String? = nil)
    -> JSONValue
{
    var fields: [JSONValue] = [
        .object(["id": "username", "type": "STRING", "purpose": "USERNAME", "label": "username", "value": .string(user)]
        ),
        .object(["id": "password", "type": "CONCEALED", "purpose": "PASSWORD", "value": .string(password)]),
        .object(["id": "notesPlain", "type": "STRING", "purpose": "NOTES", "label": "notesPlain"])
    ]
    if let code { fields.append(.object(["id": "TOTP_1", "type": "OTP", "value": .string(code), "totp": "000000"])) }
    return .object([
        "id": .string(id), "title": "Shop", "category": "LOGIN", "vault": .object(["id": "v1", "name": "Private"]),
        "additional_information": .string(user), "fields": .array(fields),
        "urls": .array(urls.enumerated().map { .object(["primary": .bool($0 == 0), "href": .string($1)]) })
    ])
}

/// A folder with a program in the tool's place that answers as `op` does. `files` go beside it: `items.json` is what
/// the account has, and the words in `fail` are said instead of an answer.
func onePasswordStandIn(_ files: [String: String] = [:]) throws -> OnePasswordTool {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("op-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let tool = OnePasswordTool(folder: folder, trusts: { _ in true })
    for (name, text) in files.merging([tool.program.lastPathComponent: script], uniquingKeysWith: { $1 }) {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.program.path)
    return tool
}
/// Puts words in one of the stand-in's files, or takes it away.
func tell(_ tool: OnePasswordTool, _ name: String, _ words: String?) throws {
    let file = tool.folder.appendingPathComponent(name)
    if let words { try Data(words.utf8).write(to: file) } else { try FileManager.default.removeItem(at: file) }
}
func drop(_ tool: OnePasswordTool) { try? FileManager.default.removeItem(at: tool.folder) }
/// The commands it was started with, in order, each with who started it.
func heard(_ tool: OnePasswordTool) -> [String] {
    ((try? String(contentsOf: tool.folder.appendingPathComponent("heard"), encoding: .utf8)) ?? "")
        .split(separator: "\n").map(String.init)
}

private let script = #"""
    #!/usr/bin/perl
    use strict;
    use JSON::PP;
    use POSIX ();
    my $home = $ENV{HOME};
    sub note { open(my $f, '>>', "$home/heard"); print $f "@_\n"; close $f; }
    sub kept { open(my $f, '<', "$home/$_[0]") or return; local $/; return <$f>; }
    note('overlap') if -e "$home/busy";
    open(my $busy, '>', "$home/busy"); close $busy;
    END { unlink "$home/busy" }
    note(@ARGV);
    note('under', getppid(), 'session', syscall(310, 0), 'home', $home, 'app', $ENV{OP_BIOMETRIC_UNLOCK_ENABLED});
    select(undef, undef, undef, 0.05);
    if (my $words = kept('fail')) { print STDERR "[ERROR] 2026/12/28 16:01:42 $words\n"; exit 1; }
    my $items = decode_json(kept('items.json') || '[]');
    if ("@ARGV[0,1]" eq 'account list') {
        my @mine = (email => 'robin@example.com', user_uuid => 'u');
        print encode_json([map { {@mine, url => "$_.1password.com", account_uuid => $_} } 'my', 'work']);
    } elsif ("@ARGV[0,1]" eq 'item list') {
        delete $_->{fields} for @$items;
        print encode_json($items);
    } elsif ("@ARGV[0,1]" eq 'item get') {
        my ($item) = grep { $_->{id} eq $ARGV[2] } @$items;
        delete $_->{value} for grep { !grep { $_ eq '--reveal' } @ARGV } @{$item->{fields}};
        print encode_json($item);
    }
    """#
