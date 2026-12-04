import AppKit
import Core
import TestSupport
import Testing

@testable import KelpApp
@testable import KelpKit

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

@Test func headingsAreMarkdownsSymbols() {
    let text = "# Title\ntext\n## Part two\n```\n# not one\n```\n#tag\n"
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
    #expect(await shown(rig.repo) == ["Open Project “repo” | \(place) | ↩", "Show in Finder |  | ⌘↩"])
    let folder = tmp().path, name = (folder as NSString).lastPathComponent
    #expect(
        await shown(folder).first == "Add Project “\(name)” | \((folder as NSString).abbreviatingWithTildeInPath) | ↩")
    #expect(await shown("nik@devbox") == ["Open “devbox” over SSH… | as nik | ↩"])
}

/// A bare word that is a Host in ~/.ssh/config puts its SSH row first and keeps what the word finds below it ("devbox"
/// may mean devbox.ts); a host with a user lists its row alone, as a link or a path does.
@MainActor
@Test(arguments: [
    ("devbox", ["Open “devbox” over SSH…", "devbox.ts"]), ("nik@devbox", ["Open “devbox” over SSH…"])
])
func aHostWordKeepsWhatItFindsBelowItsRow(typed: String, shown: [String]) async throws {
    let rig = try await AppRig(files: ["devbox.ts": "x\n"])
    defer { rig.done() }
    let open = QuickOpen(app: rig.app)
    open.build()
    open.list(query: "")
    #expect(try await waitFor { open.files.paths.count == 1 })
    open.sshHosts = ["devbox"]   // as read from ~/.ssh/config when the palette shows
    open.field.stringValue = typed
    open.filter()
    await open.scoring?.value
    #expect(open.rows.compactMap { if case .item(let it) = $0 { it.title } else { nil } } == shown)
}

/// ⌘↩ does the selected row's other thing, and on a row without one what ↩ does. The panel takes it before the menus.
@MainActor @Test(arguments: [true, false]) func commandReturnDoesARowsOtherThing(other: Bool) async throws {
    let rig = try await AppRig()
    defer { rig.done() }
    let open = rig.app.quickOpen
    open.show(commandsOnly: false)
    await open.filesLoad?.value   // which lists the rows again
    await open.scoring?.value
    var ran: [String] = []
    var row = QuickOpen.Item(kind: "Link", icon: "", title: "Row", detail: "", action: { ran.append("action") })
    if other { row.alternate = { ran.append("other") } }
    open.setRows([row], grouped: false)
    let key = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    #expect(open.panel.performKeyEquivalent(with: key))
    #expect(try await waitFor { ran == [other ? "other" : "action"] })
}

/// The palette finds a command by the everyday words it declares ("zoom" for text size), read with its title.
@MainActor
@Test(arguments: [
    ("zoom", "Bigger Text"), ("zoom", "Smaller Text"), ("split", "New Terminal to the Right"),
    ("reopen last tab", "Reopen Closed Tab"), ("font size", "Default Text Size")
])
func thePaletteKnowsEverydayWords(query: String, finds title: String) {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.all)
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
