import AppKit
import Core
import Foundation
import TestSupport
import Testing
import os

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

@MainActor @Test func theFirstCharacterSaysWhatQuickOpenLists() {
    #expect(QuickOpen.Prefix(":120") == .line(120))
    #expect(QuickOpen.Prefix(":120:8") == .line(120, column: 8))
    #expect(QuickOpen.Prefix(":") == .line(nil))
    #expect(QuickOpen.Prefix("/Sources/Daemon") == .files("Sources/Daemon"))
    #expect(QuickOpen.Prefix("file:notes") == .files("notes"))
    #expect(QuickOpen.Prefix("@init") == .symbols("init"))
    #expect(QuickOpen.Prefix("@@Basket") == .everywhere("Basket"))
    #expect(QuickOpen.Prefix("plain") == nil)
    #expect(QuickOpen.Prefix("#12") == nil)
}

/// Their lines are the editor's, which goes on after what other programs break a line with.
@Test(arguments: ["\n", "\r\n"]) func headingsAreMarkdownsSymbols(lineBreak: String) {
    let text = "# Title\nte\u{2028}xt\n## Part two\n```\n# not one\n```\n#tag\n".replacing("\n", with: lineBreak)
    #expect(
        QuickOpen.headings(text) == [
            CodeSymbol(name: "Title", kind: "h1", line: 1), CodeSymbol(name: "Part two", kind: "h2", line: 3)
        ])
}

/// "#": the project's open pull requests are Issues', as its watch read them last (no `gh` run for a keystroke); what's
/// typed after filters them.
@MainActor @Test func pullRequestsComeFromTheirWatch() async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    rig.app.extensions.reload()   // "#" is the Issues built-in's
    rig.app.workbench.workspaceId = rig.workspace.id
    let fix = GitHub.PullRequest(
        number: 7, title: "Fix login", url: "", author: "amy", headRefName: "fix", isDraft: false, state: "OPEN",
        checks: .init())
    // The watch's own first reading (this folder has no GitHub remote) lands before the one the test stands in for.
    #expect(try await waitFor(10) { rig.app.latest(PRsEvent.self, rig.workspace.repoId) != nil })
    rig.app.land(PRsEvent(repo: rig.workspace.repoId, prs: [fix]))
    let open = rig.app.quickOpen
    func shown(_ typed: String) async -> [String] {
        open.show(commandsOnly: false, text: typed)
        await open.prefixedLoad?.value
        return open.rows.compactMap { if case .item(let it) = $0 { it.title } else { nil } }
    }
    #expect(await shown("#7") == ["#7 Fix login"])
    #expect(await shown("#login") == ["#7 Fix login"])
    #expect(await shown("#9").isEmpty)
    rig.app.land(PRsEvent(repo: rig.workspace.repoId, error: "GitHub CLI isn't signed in — run gh auth login."))
    #expect(await shown("#") == ["GitHub CLI isn't signed in — run gh auth login."])
}

/// Attach to tmux names its wait only once the sessions take a second: a quick answer comes with nothing flashing
/// before it.
@MainActor @Test func tmuxSessionsComeWithoutAFlashOfTheirWait() async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    rig.app.workbench.workspaceId = rig.workspace.id
    let open = rig.app.quickOpen
    open.showTmux()
    let headings = open.rows.compactMap { if case .heading(let h) = $0 { h } else { nil } }
    #expect(headings.isEmpty)
    open.panel.floatAway()
}

private func url(_ text: String) -> URL { URL(string: text) ?? URL(fileURLWithPath: "/") }

/// What ⌘P makes of a pasted address: a pull request's link, any other link, a folder that's there (~ expanded), or a
/// host with a user or from ~/.ssh/config. Anything else is searched as before.
@MainActor
@Test(
    arguments: [
        (
            "https://github.com/acme/web/pull/212",
            .pullRequest(
                url("https://github.com/acme/web/pull/212"), repository: "https://github.com/acme/web", number: 212)
        ),
        (
            "https://github.com/acme/web/pull/212/files",
            .pullRequest(
                url("https://github.com/acme/web/pull/212/files"), repository: "https://github.com/acme/web",
                number: 212)
        ),
        ("https://example.com/docs?a=1", .link(url("https://example.com/docs?a=1"))),
        ("~/code/shop", .folder(("~/code/shop" as NSString).expandingTildeInPath)),
        ("/srv/app/", .folder("/srv/app")), ("/srv/none", nil), ("nik@devbox", .ssh("nik@devbox")),
        ("devbox", .ssh("devbox")), ("notes", nil), ("a b@c", nil), ("@init", nil), ("@@Basket", nil)
    ] as [(String, QuickOpen.Pasted?)])
func aPastedAddressIsRecognised(text: String, pasted: QuickOpen.Pasted?) {
    let folders = [("~/code/shop" as NSString).expandingTildeInPath, "/srv/app"]
    #expect(QuickOpen.Pasted(text, sshHosts: ["devbox"], isFolder: folders.contains) == pasted)
}

/// A pasted address's first row does the obvious thing and its second the other (⌘↩): a project's pull request opens
/// in Kelp, found by the pull requests read from there or by the project's origin, and another link in the Browser; a
/// folder is added, or opened when it's a project; a host opens the SSH sheet.
@MainActor @Test func aPastedAddressListsWhatItOpens() async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    let open = rig.app.quickOpen
    func shown(_ typed: String) async -> [String] {
        open.show(commandsOnly: false, text: typed)
        await open.filesLoad?.value   // the project's files, once listed, list the rows again
        await open.scoring?.value
        return open.rows.compactMap {
            if case .item(let it) = $0 { "\(it.title) | \(it.detail) | \(it.key)" } else { nil }
        }
    }
    let read = GitHub.PullRequest(
        number: 212, title: "Keep the page", url: "https://github.com/acme/web/pull/212", author: "amy",
        headRefName: "fix", isDraft: false, state: "OPEN", checks: .init())
    rig.app.land(PRsEvent(repo: rig.project.id, prs: [read]))
    let browser = "Open in Browser | github.com | ⌘↩"
    #expect(
        await shown("https://github.com/acme/web/pull/212") == [
            "Open Pull Request #212 | acme/web · Keep the page | ↩", browser
        ])
    try rig.git("remote", "add", "origin", "https://github.com/acme/api.git")
    #expect(await shown("https://github.com/acme/api/pull/3") == ["Open Pull Request #3 | acme/api | ↩", browser])
    #expect(await shown("https://github.com/someone/else/pull/1") == ["Open Link | github.com | ↩", browser])
    let place = (rig.repo as NSString).abbreviatingWithTildeInPath
    #expect(await shown(rig.repo) == ["Open Project “repo” | \(place) | ↩", "Reveal in Finder |  | ⌘↩"])
    let folder = tmp().path, name = (folder as NSString).lastPathComponent
    #expect(
        await shown(folder).first == "Add Project “\(name)” | \((folder as NSString).abbreviatingWithTildeInPath) | ↩")
    #expect(await shown("nik@devbox") == ["Open “devbox” over SSH… | as nik | ↩"])
}

/// A local link opened in a project on a host is the host's page: its port comes here first (`ports.forward`) and the
/// link opens at the port it has here, from ⌘P's pasted link as from a ⌘-click in the terminal. Another site, and any
/// link in a project on this Mac, opens as it is, and nothing is asked.
@MainActor
@Test(arguments: [
    ("http://localhost:5173/a?b=1", true, "http://localhost:49152/a?b=1"),
    ("http://127.0.0.1:8080/", true, "http://127.0.0.1:49152/"),
    ("https://example.com/", true, "https://example.com/"),
    ("http://localhost:5173/", false, "http://localhost:5173/")
])
func aLocalLinkInAHostsProjectOpensThroughItsPort(link: String, onHost: Bool, opens: String) async throws {
    _ = NSApplication.shared   // what a banner shows on
    let daemon = try Forwarder()
    defer { daemon.close() }
    let folder = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    if onHost {
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
            .write(to: folder.appendingPathComponent(RemoteHost.marker))
    }
    let app = AppModel(builtins: []), client = try RPCClient(socket: daemon.path)
    defer { client.close() }
    app.daemon.use(client)
    app.worktrees = [Worktree(id: "w1", repoId: "r1", branch: "main", path: folder.path)]
    app.workbench.workspaceId = "w1"
    let port = URLComponents(string: link)?.port ?? 80
    let asks = opens == link ? [] : [port]

    #expect(await PreviewLinks.hostLink(link, in: "w1", app) == opens)
    #expect(daemon.asked.withLock { $0 } == asks)
    // ⌘P's Open Link (the Browser tab, of which there is none here) brings the port the same way.
    let rows = await QuickOpen(app: app).pastedRows(.link(try #require(URL(string: link))))
    let open = try #require(rows.first)
    #expect(open.title == "Open Link")
    open.action()
    #expect(try await waitFor { daemon.asked.withLock { $0 } == asks + asks })
    await mainActorTurns()
    #expect(daemon.asked.withLock { $0 } == asks + asks)
}

/// A daemon that brings every port asked for (`ports.forward`) to 49152 here, and notes the ports asked.
private final class Forwarder: Sendable {
    let path = tmp().path + "/kelp-fwd-\(getpid()).sock", server: Int32
    let asked = OSAllocatedUnfairLock<[Int]>(initialState: [])

    init() throws {
        server = try Unix.listen(path)
        let (server, asked) = (server, asked)
        Thread.detachNewThread {   // until the app's client hangs up (the test's end)
            let fd = accept(server, nil, nil)
            defer { Darwin.close(fd) }
            var lines = LineBuffer(), buf = [UInt8](repeating: 0, count: 65536)
            while case let n = read(fd, &buf, buf.count), n > 0 {
                for line in lines.append(Data(buf[0..<n])) {
                    guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                        let id = m["id"] as? Int, m["method"] as? String == PortsForward.name,
                        let port = (m["params"] as? [String: Any])?["port"] as? Int
                    else { continue }
                    asked.withLock { $0.append(port) }
                    let reply = #"{"jsonrpc":"2.0","id":\#(id),"result":{"port":49152}}"# + "\n"
                    _ = Unix.writeAll(fd, Data(reply.utf8))
                }
            }
        }
    }

    func close() {
        Darwin.close(server)
        unlink(path)
    }
}

/// A bare word that is a Host in ~/.ssh/config puts its SSH row first and keeps what the word finds below it ("devbox"
/// may mean devbox.ts); a host with a user lists its row alone, as a link or a path does.
@MainActor
@Test func aHostWordKeepsWhatItFindsBelowItsRow() async throws {
    let rig = try await AppRig(files: ["devbox.ts": "x\n"])
    defer { rig.done() }
    let open = QuickOpen(app: rig.app)
    open.build()
    open.list(query: "")
    #expect(try await waitFor { open.files.paths.count == 1 })
    open.sshHosts = ["devbox"]   // as read from ~/.ssh/config when the palette shows
    for (typed, shown) in [
        ("devbox", ["Open “devbox” over SSH…", "devbox.ts"]), ("nik@devbox", ["Open “devbox” over SSH…"])
    ] {
        open.field.stringValue = typed
        open.filter()
        await open.scoring?.value
        #expect(open.rows.compactMap { if case .item(let it) = $0 { it.title } else { nil } } == shown, "\(typed)")
    }
}

/// ⌘↩ does the selected row's other thing, and on a row without one what ↩ does. The panel takes it before the menus.
@MainActor @Test(arguments: [true, false]) func commandReturnDoesARowsOtherThing(other: Bool) throws {
    _ = testHome
    _ = NSApplication.shared
    let open = QuickOpen(app: AppModel(builtins: []))
    open.build()
    var ran: [String] = []
    var row = QuickOpen.Item(kind: "Link", icon: "", title: "Row", detail: "", action: { ran.append("action") })
    if other { row.alternate = { ran.append("other") } }
    open.setRows([row], grouped: false)
    open.table.selectRowIndexes([0], byExtendingSelection: false)
    let key = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    #expect(withExtendedLifetime(open) { open.panel.performKeyEquivalent(with: key) })
    #expect(ran == [other ? "other" : "action"])
}

/// The palette finds a command by the everyday words it declares ("zoom" for text size), read with its title.
@MainActor
@Test(arguments: [
    ("zoom", "Bigger Text"), ("zoom", "Smaller Text"), ("split", "New Terminal to the Right"),
    ("split", "New Terminal Beside"),
    ("reopen last tab", "Reopen Closed Tab"), ("font size", "Default Text Size")
])
func thePaletteKnowsEverydayWords(query: String, finds title: String) {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let items = app.extensions.all.commands.map {
        QuickOpen.Match(title: $0.title, command: true, keywords: $0.keywords)
    }
    #expect(QuickOpen.best(items, query).map { items[$0].title }.contains(title))
}

/// A command whose title has the word comes before one that only declares it.
@Test func aTitleMatchComesBeforeAKeywordMatch() {
    let items = [
        QuickOpen.Match(title: "Bigger Text", command: true, keywords: ["zoom in"]),
        QuickOpen.Match(title: "Zoom", command: true), QuickOpen.Match(title: "Smaller Text", command: true)
    ]
    #expect(QuickOpen.best(items, "zoom") == [1, 0])
}
