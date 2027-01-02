import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// A remote project's terminal offers Open, Quick Look (⌘Y) and Copy Path on a path it printed, though the file is on
/// the host, and no Reveal in Finder; Copy Path gives the path there. A word isn't a path, and a terminal on this Mac
/// finds its paths here.
@MainActor @Test func aHostTerminalsMenuHasThePathItems() throws {
    _ = testHome
    let remote = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: remote) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: remote.appendingPathComponent(RemoteHost.marker))
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let s = Session(id: "menu-host", worktreeId: "w", cwd: remote.path, command: "zsh", agent: Session.shellAgent)
    app.upsert(s)
    let pane = PaneView(session: s, app: app), menu = NSMenu()
    pane.addLinkItems(to: menu, words: ["test-results/login/test-failed-1.png"])
    #expect(menu.items.map(\.title) == ["Open", "Quick Look", "Copy Path", ""])
    let look = try #require(menu.items.first { $0.title == "Quick Look" })
    #expect(KeyBindings.display(KeySpec(key: look.keyEquivalent, mods: .init(look.keyEquivalentModifierMask))) == "⌘Y")
    let none = NSMenu()
    pane.addLinkItems(to: none, words: ["redirect"])
    #expect(none.items.isEmpty)
    #expect(PaneView.hostPath(["test-results/x.png"], cwd: remote.path)?.path == "/srv/app/test-results/x.png")
    #expect(PaneView.hostPath(["/tmp/shot.png:3"], cwd: remote.path)?.path == "/tmp/shot.png")
    #expect(PaneView.hostPath(["redirect"], cwd: remote.path) == nil)
    #expect(PaneView.hostPath(["test-results/x.png"], cwd: tmp().path) == nil)
}

/// ⇧⌘-click on a path previews it in Quick Look, as ⌘Y does, instead of opening it.
@MainActor @Test func shiftCommandClickPreviewsAPath() throws {
    _ = testHome
    let dir = tmp()
    try "%PDF".write(to: dir.appendingPathComponent("report.pdf"), atomically: true, encoding: .utf8)
    let app = AppModel(builtins: Builtins.tested)
    let s = Session(id: "shift-click", cwd: dir.path, command: "zsh", agent: Session.shellAgent, status: .idle)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    var shown: [String] = []
    #expect(pane.openPath("report.pdf", [.command, .shift]) { shown.append($0.lastPathComponent) })
    #expect(shown == ["report.pdf"])
}

/// On a host a relative path is read from the folder the terminal's shell is in there, "../" climbing out of it, and
/// "~/x" from the home there; a word, a full path or a path from the home needs no folder.
@Test(
    arguments: [
        ("report.pdf", "/srv/app/sub", "/srv/app/sub/report.pdf"),
        ("../notes.md:3", "/srv/app/sub", "/srv/app/notes.md:3"),
        ("./x/../y.log", "/srv", "/srv/y.log"),
        ("~/x.md", "/srv/app", nil), ("/tmp/x.png", "/srv/app", nil), ("redirect", "/srv/app", nil),
        ("x.md", nil, nil), ("x.md", "app", nil)
    ] as [(String, String?, String?)])
@MainActor func aHostPathIsReadFromTheShellsFolder(token: String, folder: String?, read: String?) {
    #expect(TerminalPaths.inFolder(token, folder) == read)
}

/// A host terminal's path items follow its shell's folder there: Copy Path gives "../notes.md" from a subfolder as the
/// project's file, a path above the project as itself, and "~/x" as it is; ⌘Y and ⌘-click take "~/x" to copy here.
@MainActor @Test func aHostTerminalReadsPathsFromItsFolder() throws {
    _ = testHome
    _ = NSApplication.shared   // the copy's banner: there is no daemon here
    let remote = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: remote) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: remote.appendingPathComponent(RemoteHost.marker))
    let rows: [(String, String?, String?)] = [
        ("../notes.md", "/srv/app/sub", "/srv/app/notes.md"),
        ("../../x.log", "/srv/app/sub", "/srv/x.log"),
        ("~/x.log", "/srv/app", "~/x.log"),
        ("src/a.ts", nil, "/srv/app/src/a.ts")
    ]
    for (word, folder, path) in rows {
        #expect(PaneView.hostPath([word], cwd: remote.path, folder: folder)?.path == path, "\(word)")
    }
    let app = AppModel(builtins: Builtins.tested)
    let s = Session(id: "home-host", worktreeId: "w", cwd: remote.path, command: "zsh", agent: Session.shellAgent)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    #expect(pane.quickLook(["~/notes.md"]) { _ in })
    #expect(TerminalPaths.openOnHost("~/notes.md", cwd: remote.path, workspace: "w", in: app))
}
