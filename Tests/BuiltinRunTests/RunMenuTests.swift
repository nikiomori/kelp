import AppKit
import Core
import Testing

@testable import AppTestKit
@testable import BuiltinRun
@_spi(Window) @testable import KelpKit

@MainActor private func row(
    _ name: String, _ command: String, kind: String = "other", file: String = "", folder: String = ""
)
    -> Runs.Row
{
    var made = Runs.Row(id: name, name: name, command: command, kind: kind, file: file, folder: folder)
    made.purpose = Runs.purpose(made)
    return made
}

/// The Run menu orders a program's commands by what they're for: run.detect's kind, then the name for what kinds
/// don't say (deploys and releases; smoke and e2e tests), installs first. A Dockerfile's "run" builds an image: not
/// the everyday server.
@MainActor @Test func aCommandsPurposeComesFromItsKindThenItsName() {
    #expect(Runs.purpose(row("dev", "npm run dev", kind: "run")) == .run)
    #expect(Runs.purpose(row("run", "docker build .", kind: "run", file: "Dockerfile")) == .other)
    #expect(Runs.purpose(row("test", "npm test", kind: "test")) == .test)
    #expect(Runs.purpose(row("e2e:ci", "playwright test")) == .test)
    #expect(Runs.purpose(row("lint", "eslint .", kind: "lint")) == .build)
    #expect(Runs.purpose(row("deploy:prod", "fly deploy", kind: "build")) == .deploy)   // the name says more
    #expect(Runs.purpose(row("setup", "./setup.sh", kind: "run")) == .install)
    var install = row("Install", "npm ci", kind: "install")
    install.install = true
    #expect(Runs.purpose(install) == .install)
}

/// Where a command comes from, in a word: its program as people call it, and the folder it runs in.
@MainActor @Test func aCommandsSourceIsItsProgramAndFolder() {
    #expect(Runs.source(row("dev", "npm run dev", folder: "apps/web")) == "npm · web")
    #expect(Runs.source(row("up", "docker compose up")) == "compose")
    #expect(Runs.source(row("t", ".venv/bin/pytest")) == "venv")
    #expect(Runs.source(row("s", "./scripts/go.sh")) == "scripts/go.sh")
    #expect(
        Runs.source(Runs.Row(id: "kelp:run", name: "run", command: "make dev", file: ".kelp.yaml"))
            == ".kelp.yaml")
}

/// A project's commands file as the trust question names it: from its first folder that starts with a dot.
@MainActor @Test func aCommandsFileIsNamedFromItsDotFolder() {
    #expect(Runs.shortName("/p/.codex/environments/environment.toml") == ".codex/environments/environment.toml")
    #expect(Runs.shortName("/Users/a/p/.conductor/settings.toml") == ".conductor/settings.toml")
    #expect(Runs.shortName("/Users/a/p/conductor.json") == "conductor.json")
}

/// A page a run printed reaches Run through the built-ins' events (`Contributions.events`), not a case of the shell's
/// own: the run's chip holds it for a click.
@MainActor @Test func aPageARunPrintedReachesRunThroughItsEvents() {
    let app = AppModel(builtins: [Builtins.run])
    app.extensions.reload()
    let runs = app.part { Runs(app: app) }
    runs.state.active["s"] = .init(workspace: "w", choice: "kelp:run")
    app.handle(DevServerEvent(worktree: "w", url: "http://localhost:3000", session: "s"))
    #expect(runs.state.active["s"]?.url == "http://localhost:3000")
}

/// Forward a Port… opens the page of a pasted address through the port it got here; a port or host:port opens nothing.
@Test(arguments: [
    ("http://localhost:5173/login", "http://localhost:10173/login"),
    (" https://127.0.0.1:8443/a?b=1#c ", "https://localhost:10173/a?b=1#c"),
    ("http://db.internal/", "http://localhost:10173/"),
    ("5173", nil), ("localhost:5173", nil), ("db.internal:5432", nil), ("ftp://a.example:21/", nil)
])
@MainActor func aPastedAddressOpensItsPageThroughThePortHere(text: String, page: String?) {
    #expect(Runs.page(text, here: 10173) == page)
}

/// A command's grey words are its command line on one line, cut with "…" when long, then its folder.
@MainActor
@Test(arguments: [
    ("make dev", "", "make dev"), ("npm run dev", "apps/web", "npm run dev · web"),
    ("a\n  b", "", "a b"), (String(repeating: "x", count: 60), "", String(repeating: "x", count: 47) + "…")
])
func aCommandShowsWhatItRuns(command: String, folder: String, note: String) {
    #expect(Runs.note(row("dev", command, folder: folder)) == note)
}

/// A command's symbol is painted in its colour, Kelp's own drawings (the terminal) as macOS's symbols are.
@MainActor @Test(arguments: ["terminal", "hammer"])
func aCommandsSymbolTakesItsColour(name: String) throws {
    let image = try #require(Runs.tinted(name, .systemRed))
    let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    let drawn = (0..<rep.pixelsWide).flatMap { x in (0..<rep.pixelsHigh).compactMap { rep.colorAt(x: x, y: $0) } }
        .filter { $0.alphaComponent > 0.9 }.compactMap { $0.usingColorSpace(.sRGB) }
    #expect(!image.isTemplate && !drawn.isEmpty && drawn.allSatisfy { $0.redComponent > 0.7 })
    // A see-through grey stays one: it isn't laid over the symbol's own black.
    let grey = try #require(Runs.tinted(name, .black.withAlphaComponent(0.5)))
    let faint = try #require(grey.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
    let most = (0..<faint.pixelsWide).flatMap { x in
        (0..<faint.pixelsHigh).compactMap { faint.colorAt(x: x, y: $0)?.alphaComponent }
    }.max()
    #expect(try #require(most) < 0.6)
}
