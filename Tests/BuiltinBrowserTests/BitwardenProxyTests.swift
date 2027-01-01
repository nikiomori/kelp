import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser

/// Bitwarden's tool connects through Kelp, and what it sends and gets comes through whole. A server nobody reaches ends
/// the call at once, and only the tool's own key opens the way.
@Test(
    .timeLimit(minutes: 1),
    arguments: [
        ("own", "/session", true), ("own", "https://nobody.invalid", false), ("own", "https://127.0.0.1:1", false),
        ("own", "http://localhost", false),   // asks the proxy for a page, not for a connection
        ("another", "/session", false), ("none", "/session", false)
    ])
func onlyBitwardensToolIsLetThrough(key: String, page: String, through: Bool) async throws {
    let site = try await LoginSite(), proxy = try await BitwardenProxy.start()
    defer {
        site.stop()
        proxy.stop()
    }
    let port = try #require(URL(string: proxy.address)?.port)
    let ways = [
        "own": proxy.address, "another": "http://kelp:guess@127.0.0.1:\(port)", "none": "http://127.0.0.1:\(port)"
    ]
    let sent = (0..<40_000).map(String.init).joined(separator: "-")   // the site shows it again
    let curl = try await Subprocess.run(
        [
            "/usr/bin/curl", "-sSk", "-m", "25", "-H", "Expect:", "--data-binary", "@-", "--proxy",
            try #require(ways[key]),
            page.hasPrefix("/") ? site.origin + page : page
        ], cwd: "/", env: [:], stdin: Data("user=ada&password=\(sent)".utf8), timeLimit: 30)
    let shown = String(decoding: curl.stdout, as: UTF8.self), said = String(decoding: curl.stderr, as: UTF8.self)
    #expect((curl.status == 0) == through, "\(said)")
    #expect(site.seen == (through ? ["POST /session"] : []) && shown.contains(sent) == through)
}

/// The tool is told of the proxy in the one way it reads, and the way is closed when the tool has ended.
@Test(.timeLimit(minutes: 1)) func bitwardensToolConnectsThroughKelp() async throws {
    let site = try await LoginSite(),
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "bw-\(UUID().uuidString)")
    let tool = BitwardenTool(folder: folder, trusts: { _ in true }), told = folder.appendingPathComponent("told")
    defer {
        site.stop()
        drop(tool)
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("#!/bin/sh\nprintf %s \"$https_proxy\" > told\nexec /usr/bin/curl -sSk \"$1\"\n".utf8).write(
        to: tool.program)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.program.path)
    try await tool.run([site.origin + "/login"])
    #expect(site.seen.count == 1)
    let proxy = try String(contentsOf: told, encoding: .utf8)
    #expect(proxy.hasPrefix("http://kelp:"))
    let late = try await Subprocess.run(
        ["/usr/bin/curl", "-sSk", "--proxy", proxy, site.origin + "/login"], cwd: "/", env: [:], timeLimit: 30)
    #expect(late.status != 0 && site.seen.count == 1)
}

/// What the tool says last is what the user reads, but a server out of reach is said in plain words.
@Test(arguments: [
    (
        "FetchError: request to https://vault.bitwarden.com/identity/connect/token failed, reason:",
        "Can’t reach vault.bitwarden.com"
    ),
    (
        "FetchError: request to https://v.example/identity/connect/token failed, reason: "
            + "Proxy connection ended before receiving CONNECT response", "Can’t reach v.example"
    ),
    (
        "FetchError: request to https://v.example/api failed, reason: self-signed certificate",
        "FetchError: request to https://v.example/api failed, reason: self-signed certificate"
    ),
    ("Username or password is incorrect. Try again.", "Username or password is incorrect. Try again.")
])
func aServerOutOfReachIsNamed(said: String, shown: String) {
    #expect(BitwardenTool.reason("? Master password: [hidden]\n\u{1B}[2K\(said) \n") == shown)
}
