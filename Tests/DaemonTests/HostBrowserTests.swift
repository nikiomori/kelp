import Agents
import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon

/// A host's `kelp browser`, end to end but for ssh: the sh script that goes to the host (`HostKelp.shim`) talks to
/// the session's socket here, as the forwarded socket would bring it, and kelpd answers as the agent's session.
/// The stand-in ssh (`localSSH`) runs what goes to the host on this Mac and logs what goes to the connection (`-O`).
struct HostPage {
    let home = tmp(), session: String
    let browser: HostBrowser, remote: RemoteHost
    /// What kelpd was asked, with the page it told (`HostBrowser.page`), and what it answers.
    let asked = OSAllocatedUnfairLock<[(method: any Answered, page: JSONValue?)]>(initialState: [])

    init(answer: @escaping @Sendable (any Answered) throws -> JSONValue) throws {
        let remotes = Remotes(home: home, ssh: localSSH)
        try FileManager.default.createDirectory(atPath: remotes.controlDir, withIntermediateDirectories: true)
        remote = remotes.host("box", path: Paths.real(home.path) ?? home.path)   // as the host's shell says it
        let store = try Store()   // the session, whose workspace its page opens in
        session = try store.save(
            Session(worktreeId: "w1", cwd: home.path, command: "claude", agent: "claude", argv: [])
        ).id
        browser = HostBrowser(root: home, remotes: remotes, forwards: Forwards(store: store), store: store)
        let asked = asked
        browser.answer.withLock {
            $0 = { _, method in
                asked.withLock { $0.append((method, HostBrowser.page)) }
                return try answer(method)
            }
        }
        try browser.listen(session, remote: remote, dir: "")
    }

    /// Runs `kelp <words>` on the "host" in `cwd`, with `stdin`, as the agent's Bash tool would.
    func kelp(_ words: [String], stdin: String? = nil, cwd: URL? = nil, socket: String? = nil) async throws -> (
        status: Int32, out: String, err: String
    ) {
        // The source of `HostKelp.shim`: the sanitized run in CI can't see Core's resource bundle.
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Core/Resources/kelp-on-host.sh")
        let sh = FileManager.default.isExecutableFile(atPath: "/bin/dash") ? "/bin/dash" : "/bin/sh"   // as on Linux
        var env = ProcessInfo.processInfo.environment
        env["KELP_SOCKET"] = socket ?? browser.macSocket(session)
        let run = try await Subprocess.run(
            [sh, script.path] + words, cwd: (cwd ?? home).path, env: env, stdin: stdin.map { Data($0.utf8) },
            timeLimit: 30 * testSlowness)
        return (run.status, String(decoding: run.stdout, as: UTF8.self), String(decoding: run.stderr, as: UTF8.self))
    }
}

private let shop: JSONValue = .object(["title": "Shop", "url": "http://localhost:3000/"])

/// A command's words reach kelpd whole (spaces, quotes, an empty one), and its answer prints as the CLI prints it.
@Test func aHostsKelpBrowserIsAnsweredAsTheSessionsAgent() async throws {
    let page = try HostPage { _ in .object(["element": .string(#"textbox "Name""#)]) }
    defer { page.browser.end(page.session) }
    let typed = try await page.kelp(["browser", "type", "e3", #"it's "a b""#, "--submit"])
    #expect(typed.status == 0 && typed.out == "type e3 textbox \"Name\" → done\n", "\(typed)")
    let call = try #require(page.asked.withLock { $0.first?.method } as? UIBrowser)
    #expect(call.action == .type && call.worktreeId == "w1")
    #expect(call.args == .object(["ref": "e3", "text": .string(#"it's "a b""#), "submit": true]))
    #expect(page.asked.withLock { $0.first?.page } == .object(["host": "box"]))
}

/// With no words, stdin's lines are the steps: each answered under its own line, and the first that fails stops the
/// rest, as `kelp browser <<'EOF'` does on the Mac. An eval line keeps its script as written.
@Test func aHostsListOfStepsStopsAtTheFirstThatFails() async throws {
    let page = try HostPage { method in
        guard let call = method as? UIBrowser, call.action != .click else { throw RPCError.internalError("No e9") }
        return call.action == .eval ? .string("2") : shop
    }
    defer { page.browser.end(page.session) }
    let run = try await page.kelp(["browser"], stdin: "info\neval 1 + 'a b'.length\nclick e9\nreload\n")
    #expect(run.status == 1)
    #expect(run.out == "› info\npage \"Shop\" http://localhost:3000/\n› eval 1 + 'a b'.length\n2\n› click e9\n")
    #expect(run.err == "error: No e9\n")
    let evals = page.asked.withLock { $0.compactMap { ($0.method as? UIBrowser)?.args?["js"]?.string } }
    #expect(evals == ["1 + 'a b'.length"])
}

/// When the Mac isn't there (no socket, or a socket the dropped connection left), the agent hears so, at once; any
/// other command than browser and open says it runs on the Mac.
@Test func aHostsKelpSaysWhenKelpIsNotThere() async throws {
    let page = try HostPage { _ in shop }
    defer { page.browser.end(page.session) }
    let stale = page.home.appendingPathComponent("stale.sock").path
    close(try Unix.listen(stale))   // the file stays, nobody listens
    for socket in [page.home.appendingPathComponent("none.sock").path, stale] {
        let run = try await page.kelp(["browser", "info"], socket: socket)
        #expect(run.status == 1 && run.err.hasPrefix("Kelp isn't connected to this host"), "\(run)")
    }
    let other = try await page.kelp(["session", "list"])
    #expect(other.status == 2 && other.err.contains("only kelp browser, kelp open and kelp tree"))
}

/// The host's localhost is the host's: open forwards its port and tells the page its network (the SOCKS proxy on the
/// connection, the ports it may reach here). What would hand the Mac to the host is refused.
@Test func aHostsOpenForwardsItsPortAndPutsThePageOnTheHost() async throws {
    let page = try HostPage { _ in shop }
    defer { page.browser.end(page.session) }
    let opened = try await page.kelp(["browser", "open", "localhost:3000"])
    #expect(opened.status == 0 && opened.out == "page \"Shop\" http://localhost:3000/\n", "\(opened)")
    let (method, told) = try #require(page.asked.withLock { $0.first })
    #expect((method as? UIBrowser)?.args?["url"] == "http://localhost:3000")
    #expect(told?["host"] == "box" && told?["ports"] == .array([3000]) && told?["proxy"]?.int != nil)
    let ssh = try String(contentsOfFile: (localSSH as NSString).deletingLastPathComponent + "/ssh.log", encoding: .utf8)
    #expect(ssh.contains("-O forward -L 127.0.0.1:3000:localhost:3000") && ssh.contains("-O forward -D 127.0.0.1:"))
    let web = "From a host, kelp browser opens http, https and about:blank"
    let refused = [
        (["x.com", "--shared"], "--shared isn't there"), (["preview:/a.html"], "preview: shows a file"),
        (["file:///etc/hosts"], web), (["FILE:///etc/hosts"], web), ([" \tfile:///etc/hosts"], web),
        (["PREVIEW:///etc/hosts"], web), (["agentweb://x"], web), (["about:srcdoc"], web)
    ]
    let before = page.asked.withLock { $0.count }
    for (words, refusal) in refused {
        let run = try await page.kelp(["browser", "open"] + words)
        #expect(run.status == 1 && run.err.hasPrefix(refusal), "\(run)")
    }
    #expect(page.asked.withLock { $0.count } == before)   // the app is asked for none of them
    for (typed, url) in [
        ("HTTPS://x.com/a", "HTTPS://x.com/a"), ("about:blank", "about:blank"), (" http://x.com ", "http://x.com")
    ] {
        #expect(try await page.kelp(["browser", "open", typed]).status == 0)
        #expect(page.asked.withLock { ($0.last?.method as? UIBrowser)?.args?["url"] } == .string(url))
    }
}

/// What a script returns is the page's words: a line spelled as a finished download names no file on the Mac, which
/// would be copied to the host and removed here. A download Kelp tells of is copied.
@Test func onlyADownloadOfKelpsIsCopiedToTheHost() async throws {
    let file = tmp().appendingPathComponent("kept.txt")
    try Data("kept".utf8).write(to: file)
    let line = "\(file.path) (done, 4 bytes)"
    let page = try HostPage { _ in .object(["downloads": .array([.string(line)])]) }
    defer { page.browser.end(page.session) }
    let dir = tmp().path, there = dir + "/downloads/kept.txt"
    try page.browser.listen(page.session, remote: page.remote, dir: dir)   // Kelp's folder on the host
    let said = try await page.kelp(["browser", "eval", "1"])
    #expect(said.status == 0 && said.out.contains(file.lastPathComponent), "\(said)")
    #expect(FileManager.default.contents(atPath: file.path) == Data("kept".utf8))
    #expect(!FileManager.default.fileExists(atPath: there))
    #expect(try await page.kelp(["browser", "click", "e1"]).out.contains(there))
    #expect(FileManager.default.contents(atPath: there) == Data("kept".utf8))
}

/// A screenshot the app took here goes to the path the agent named on the host, and only there.
@Test func aHostsScreenshotLandsOnTheHost() async throws {
    let picture = tmp().appendingPathComponent("kelp-page-1.png")
    try Data("png".utf8).write(to: picture)
    let page = try HostPage { _ in .object(["path": .string(picture.path)]) }
    defer { page.browser.end(page.session) }
    let folder = tmp()
    let run = try await page.kelp(["browser", "screenshot", "shots/a.png"], cwd: folder)
    let there = try #require(Paths.real(folder.path)) + "/shots/a.png"   // the host's shell says /private/tmp
    #expect(run.status == 0 && run.out == there + "\n", "\(run)")
    #expect(FileManager.default.contents(atPath: there) == Data("png".utf8))
    #expect(!FileManager.default.fileExists(atPath: picture.path))
    #expect(page.asked.withLock { ($0.first?.method as? UIBrowser)?.args?["path"] } == nil)   // the app's own path
}

/// What the host prints after setting up reads as its folder, and the file that says the project is a web app.
@Test func theHostsSetupIsReadAsItsFolderAndWebApp() {
    #expect(HostKelp.parse("/tmp/kelp-1000\nweb/package.json\n")! == ("/tmp/kelp-1000", "web/package.json"))
    #expect(HostKelp.parse("/tmp/kelp-1000\n")! == ("/tmp/kelp-1000", nil))
    #expect(HostKelp.parse("mkdir: no room\n") == nil)
}

/// Every agent in tmux on a host has `kelp` there, for what a goal's task needs, and a terminal has only `kelp open`.
@Test(arguments: [("claude", "t", true), ("codex", "t", true), ("codex", nil, false), (Session.shellAgent, "t", false)])
func whoHasKelpOnAHost(agent: String, tmux: String?, has: Bool) {
    let manifest = AgentManifest(id: agent, name: agent, command: agent)
    #expect(HostBrowser.wanted(manifest, tmux: tmux) == has)
}

/// The agent's command runs with Kelp's socket in its environment, the skill as a plugin folder, and Kelp's `kelp`
/// first on PATH, whatever the login shell set before it.
@Test func aHostAgentStartsWithKelpBrowser() throws {
    let dir = tmp()
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
    let kelp = dir.appendingPathComponent("bin/kelp")
    try "#!/bin/sh\n".write(to: kelp, atomically: true, encoding: .utf8)
    chmod(kelp.path, 0o700)
    var own: [String: String] = [:]
    let browsing = SessionSetup.HostBrowsing(dir: dir.path, socket: dir.path + "/s.sock", skill: true)
    let argv = SessionSetup.withHostKelp(
        ["sh", "-c", #"command -v kelp; echo "$1 $2""#, "-"], &own, browsing, flag: "--plugin-dir")
    #expect(own == ["KELP_SOCKET": dir.path + "/s.sock"])
    let found = try Subprocess.output(["/bin/sh"] + argv.dropFirst(), cwd: dir.path, env: ["PATH": "/usr/bin:/bin"])
    #expect(String(decoding: found, as: UTF8.self) == kelp.path + "\n--plugin-dir \(dir.path)/plugin\n")
}

/// What a program on the host opens (`BROWSER`): a site in the Mac's default browser, after bringing the port its
/// sign-in calls back on; the host's own page in a Browser tab; mail and another app's link in the app, as `kelp open`
/// on the Mac; anything else not at all.
@Test func aPageFromTheHostOpensWhereItBelongs() {
    let cases: [(String, HostBrowser.Opening)] = [
        ("https://github.com/login/device", .outside("https://github.com/login/device", callback: nil)),
        ("http://localhost:5173/", .tab("http://localhost:5173/")),
        ("http://127.0.0.1:8080/a", .tab("http://127.0.0.1:8080/a")),
        ("http://[::1]:3000/", .tab("http://[::1]:3000/")),
        (
            "https://accounts.example.com/auth?redirect_uri=http%3A%2F%2Flocalhost%3A8085%2Fcb&x=1",
            .outside(
                "https://accounts.example.com/auth?redirect_uri=http%3A%2F%2Flocalhost%3A8085%2Fcb&x=1", callback: 8085)
        ),
        (
            "https://a.example/?redirect_url=http://127.0.0.1:9000/",
            .outside("https://a.example/?redirect_url=http://127.0.0.1:9000/", callback: 9000)
        ),
        (
            "https://a.example/?redirect_uri=https://b.example/cb",
            .outside("https://a.example/?redirect_uri=https://b.example/cb", callback: nil)
        ),
        (
            "https://a.example/?redirect_uri=http://localhost/cb",
            .outside("https://a.example/?redirect_uri=http://localhost/cb", callback: nil)
        ),
        ("file:///etc/passwd", .refused),
        ("javascript:alert(1)", .refused),
        ("mailto:a@b.example", .app("mailto:a@b.example")),
        ("ftp://a.example/x", .app("ftp://a.example/x")),
        ("linear://acme/issue/ENG-212", .app("linear://acme/issue/ENG-212")),
        ("kelp://open?path=/etc/passwd", .refused),
        ("terminal://?cmd=id", .refused),
        ("Agent://claude?prompt=hi", .refused),
        ("preview:///etc/passwd", .refused),
        ("session:abc", .refused),
        ("https://", .refused)
    ]
    for (url, opening) in cases {
        #expect(HostBrowser.opening(url) == opening, "\(url)")
    }
}

/// `kelp open` on the host, as BROWSER runs it: a sign-in opens in the default browser with its callback's port brought
/// here first, the host's page in a tab of the session's workspace beside the terminal, and a file that isn't there
/// not at all.
@Test func aHostsKelpOpenOpensThePageOnTheMac() async throws {
    let page = try HostPage { _ in .object(["delivered": true]) }
    defer { page.browser.end(page.session) }
    let opened = OSAllocatedUnfairLock<[String]>(initialState: [])
    page.browser.outside.withLock {
        $0 = { url in
            opened.withLock { $0.append(url) }
            return true
        }
    }
    let signIn = "https://accounts.example.com/auth?redirect_uri=http%3A%2F%2Flocalhost%3A8085%2Fcb"
    #expect(try await page.kelp(["open", signIn]).status == 0)
    #expect(opened.withLock { $0 } == [signIn])
    let ssh = try String(contentsOfFile: (localSSH as NSString).deletingLastPathComponent + "/ssh.log", encoding: .utf8)
    #expect(ssh.contains("-O forward -L 127.0.0.1:8085:localhost:8085"))

    #expect(try await page.kelp(["open", "http://localhost:4173/"]).status == 0)
    let tab = try #require(page.asked.withLock { $0.last?.method } as? UIOpen)
    #expect(tab.uri == "http://localhost:4173/" && tab.split == "right" && tab.worktreeId == "w1")

    let refused = try await page.kelp(["open", "file:///nowhere/x.pdf"])
    #expect(refused.status == 1 && refused.err.contains("kelp open: /nowhere/x.pdf: It isn't on box"), "\(refused)")
    #expect(opened.withLock { $0.count } == 1 && page.asked.withLock { $0.count } == 1)
}

/// `kelp open` on the host hands mail and another app's link to the app, in the session's workspace, which opens mail
/// in Mail and asks before another app opens; what it refuses, and no argument at all, it says why.
@Test func aHostsKelpOpenSendsMailAndAppLinksToTheApp() async throws {
    let page = try HostPage { _ in .object(["delivered": true]) }
    defer { page.browser.end(page.session) }
    for link in ["mailto:a@b.example?subject=Hi", "linear://acme/issue/ENG-212"] {
        #expect(try await page.kelp(["open", link]).status == 0)
        let open = try #require(page.asked.withLock { $0.last?.method } as? UIOpen)
        #expect(open.uri == link && open.worktreeId == "w1" && open.split == nil)
    }
    let refused = try await page.kelp(["open", "javascript:alert(1)"])
    #expect(refused.status == 1, "\(refused)")
    #expect(
        refused.err.contains("Kelp opens web pages, files, mail and links to other apps, not “javascript:alert(1)”."))
    let none = try await page.kelp(["open"])
    #expect(none.status == 1 && none.err.contains("kelp open <path|url>"), "\(none)")
    #expect(page.asked.withLock { $0.count } == 2)
}

/// `kelp open` of a file on the host opens the project's file in a tab here, as a ⌘-click on its path does (the tab
/// copies a picture or a PDF here to show it): by its path from the folder it runs in, its full path or a file:// link,
/// with a line. A file elsewhere on the host opens as a copy here, in the host's own folder ("…/" ends with its name),
/// and one that isn't there not at all, the agent hearing why.
@Test func aHostsKelpOpenOpensTheProjectsFileHere() async throws {
    let page = try HostPage { _ in .object(["delivered": true]) }
    defer { page.browser.end(page.session) }
    let there = page.remote.path, sub = page.home.appendingPathComponent("out")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    let cases: [(words: String, cwd: URL, opens: String?)] = [
        ("report.pdf", page.home, page.home.path + "/report.pdf"),
        ("shot.png", sub, page.home.path + "/out/shot.png"),
        ("../report.pdf", sub, page.home.path + "/report.pdf"),
        (there + "/out/shot.png", page.home, page.home.path + "/out/shot.png"),
        ("file://" + there + "/report.pdf", sub, page.home.path + "/report.pdf"),
        ("src/x.ts:12", page.home, URL(fileURLWithPath: page.home.path + "/src/x.ts").absoluteString + "#L12"),
        ("/etc/hosts", page.home, "…/hosts"),
        ("file:///etc/hosts:3", sub, "…/hosts#L3"),
        ("../../nowhere.pdf", sub, nil)
    ]
    for (words, cwd, opens) in cases {
        let before = page.asked.withLock { $0.count }
        let run = try await page.kelp(["open", words], cwd: cwd)
        let open = page.asked.withLock { $0.count > before ? $0.last?.method as? UIOpen : nil }
        let copy = opens.flatMap { $0.hasPrefix("…/") ? String($0.dropFirst(2)) : nil }
        let matches = copy.map { name in   // kept in the host's own folder, so its tab names the host
            open.flatMap { URL(string: $0.uri)?.path }.flatMap(RemoteHost.copied) == page.remote.host
                && open?.uri.hasSuffix("/" + name) == true
        }
        #expect((matches ?? (open?.uri == opens)) && run.status == (opens == nil ? 1 : 0), "\(words): \(run)")
        #expect(open.map { $0.worktreeId == "w1" && $0.split == nil } ?? run.err.contains("It isn't on box"))
    }
}

/// `kelp open a b` opens each of them, and fails when one of them didn't open, after opening the rest.
@Test func aHostsKelpOpenOpensEveryArgument() async throws {
    let page = try HostPage { _ in .object(["delivered": true]) }
    defer { page.browser.end(page.session) }
    let run = try await page.kelp(["open", "report.pdf", "/nowhere/x.pdf", "notes.md:4"])
    let uris = page.asked.withLock { $0.compactMap { ($0.method as? UIOpen)?.uri } }
    let notes = URL(fileURLWithPath: page.home.path + "/notes.md").absoluteString + "#L4"
    #expect(uris == [page.home.path + "/report.pdf", notes])
    #expect(run.status == 1 && run.err.contains("/nowhere/x.pdf"), "\(run)")
    #expect(try await page.kelp(["open", "report.pdf", "notes.md"]).status == 0)
}

/// Every session on a host opens pages on the Mac: its BROWSER is `kelp open` beside Kelp's `kelp` there, which reaches
/// the session's socket. A session on this Mac opens them as the Mac does, with no BROWSER of Kelp's.
@Test func aHostSessionsBrowserIsKelpOpen() async throws {
    _ = localSSH
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let repo = try await c.call(RepoAddRemote(host: "box", path: try makeRepo()))
    let shell = AgentManifest(id: Session.shellAgent, name: "Shell", command: "/bin/zsh", args: ["-l"])
    let launch = { (cwd: String) throws -> [String] in
        var env = ["KELP_SESSION": "s1"]
        return try d.sessions.setup.launchArgv(["/bin/zsh", "-l"], cwd: cwd, manifest: shell, env: &env)
    }
    let dir = try #require(ProcessInfo.processInfo.environment["KELP_HOST_DIR"])
    let onHost = try #require(launch(repo.path).last)
    #expect(onHost.contains("export BROWSER=" + ShellQuote.word(HostKelp.browser(dir))))
    #expect(onHost.contains("export KELP_SOCKET=" + ShellQuote.word(dir + "/" + HostKelp.socketName("s1"))))
    #expect(try !launch(root.path).joined(separator: " ").contains("BROWSER"))
    d.sessions.setup.hostBrowser.end("s1")
}

/// BROWSER on the host is `kelp-open`, which Kelp's setup puts beside `kelp` there: it runs `kelp open` with the URL.
/// It runs from a folder of its own, beside a stand-in `kelp`: other tests' setups rewrite the host folder's `kelp`.
@Test func kelpOpenIsBesideKelpOnTheHost() throws {
    let setup = HostKelp.setup(session: "s1", project: "/nowhere", skill: "")
    let out = try Subprocess.output(["/bin/sh", "-s"], cwd: tmp().path, stdin: Data(setup.utf8))
    let host = try #require(HostKelp.parse(String(decoding: out, as: UTF8.self))?.dir)
    let dir = tmp().path
    try FileManager.default.createDirectory(atPath: dir + "/bin", withIntermediateDirectories: true)
    try FileManager.default.copyItem(atPath: HostKelp.browser(host), toPath: HostKelp.browser(dir))
    try "#!/bin/sh\nprintf '%s|' \"$@\"\n".write(toFile: dir + "/bin/kelp", atomically: true, encoding: .utf8)
    chmod(dir + "/bin/kelp", 0o700)
    let ran = try Subprocess.output([HostKelp.browser(dir), "https://a.example/?q=1 2"], cwd: dir)
    #expect(String(decoding: ran, as: UTF8.self) == "open|https://a.example/?q=1 2|")
}

/// The host's own page that `kelp open` brings here opens in a tab for a terminal there, as a clicked link does. An
/// agent there is held to an agent's rules, as on this Mac: such a tab is logged in as the user, so it is told to open
/// the page with `kelp browser open`, in a page of its own.
@Test func aHostsOwnPageOpensInATabOnlyForATerminal() async throws {
    let (d, _, root) = try daemon()
    func session(_ agent: String) throws -> String {
        try d.store.save(Session(worktreeId: "w1", cwd: root.path, command: agent, agent: agent, argv: [])).id
    }
    let open = UIOpen(uri: "http://localhost:4173/", split: "right", worktreeId: "w1")
    let terminal = try session(Session.shellAgent), agent = try session("claude")
    // Let through: what stops it is that no app is there to show the tab.
    await #expect { _ = try await d.answerFromHost(terminal, open) } throws: {
        ($0 as? RPCError)?.message == "The Kelp app isn't running"
    }
    await #expect { _ = try await d.answerFromHost(agent, open) } throws: {
        ($0 as? RPCError)?.message.contains("kelp browser open") == true
    }
}
