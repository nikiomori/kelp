import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

/// A remote project's terminal offers Open, Quick Look (⌘Y) and Copy Path on a path it printed, though the file is on
/// the host, and no Show in Finder; Copy Path gives the path there. A word isn't a path, and a terminal on this Mac
/// finds its paths here.
@MainActor @Test func aHostTerminalsMenuHasThePathItems() throws {
    _ = testHome
    let remote = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: remote) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: remote.appendingPathComponent(RemoteHost.marker))
    let app = AppModel(builtins: Builtins.all)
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
    let app = AppModel(builtins: Builtins.all)
    let s = Session(id: "shift-click", cwd: dir.path, command: "zsh", agent: Session.shellAgent, status: .idle)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    var shown: [String] = []
    #expect(pane.openPath("report.pdf", [.command, .shift]) { shown.append($0.lastPathComponent) })
    #expect(shown == ["report.pdf"])
}
