import AppKit
import Core
import Foundation
import Network
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

/// A session in a project on "devbox" (a stand-in folder in the test home) whose connection dropped.
@MainActor private func lostOnHost(_ app: AppModel, id: String) throws -> Session {
    let project = Paths.root.appendingPathComponent("remote/devbox/heal").path
    try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
    try JSONEncoder().encode(RemoteHost(host: "devbox", path: "/srv/app")).write(
        to: URL(fileURLWithPath: project + "/" + RemoteHost.marker))
    if app.worktree("wh") == nil {
        app.worktrees.append(Worktree(id: "wh", repoId: "rh", branch: "main", path: project))
    }
    var s = Session(id: id, worktreeId: "wh", cwd: project, command: "zsh", agent: Session.shellAgent, status: .exited)
    s.tmux = "kelp-\(id)"
    s.exitCode = 255   // ssh's: the connection dropped
    app.upsert(s)
    return s
}

/// After the Mac wakes, a terminal on screen whose host dropped attaches again by itself when its turn comes, its bar
/// saying so with only Close; after two failed tries its bar says the connection is lost and offers Reconnect, as
/// before. One out of sight doesn't try: it attaches when it is shown.
@MainActor @Test func aTerminalOnScreenReconnectsByItselfAfterAWake() async throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.all)
    app.connected = true
    let heal = HostHeal.of(app)
    heal.spacing = 0.2
    let shown = PaneView(session: try lostOnHost(app, id: "heal1"), app: app)
    let hidden = PaneView(session: try lostOnHost(app, id: "heal2"), app: app)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView?.addSubview(shown)
    shown.ghostty?.onExit?()   // its host is away
    hidden.letGo()
    #expect(shown.endedLabel.stringValue == "Connection lost" && !shown.restartButton.isHidden)
    heal.happened(.wake)
    #expect(try await waitFor { shown.endedLabel.stringValue == "Reconnecting to devbox… (after the Mac woke)" })
    #expect(shown.restartButton.isHidden && shown.heal.tries == 0)
    #expect(
        try await waitFor {
            if shown.attached { shown.ghostty?.onExit?() }   // each try fails: the host is still away
            return shown.heal.tries == HostHeal.tries && !shown.attached && shown.heal.due == nil
        })
    #expect(shown.endedLabel.stringValue == "Connection lost" && !shown.restartButton.isHidden)
    #expect(shown.restartButton.title == "Reconnect")
    #expect(hidden.heal.tries == 0 && hidden.heal.due == nil && !hidden.attached)
}

/// The bar's words while a terminal waits for its turn say what set it off.
@Test(arguments: [
    (HostHeal.Cause.wake, "Reconnecting to devbox… (after the Mac woke)"), (.network, "Reconnecting to devbox…")
])
@MainActor func theBarSaysWhyItReconnects(cause: HostHeal.Cause, words: String) {
    #expect(PaneView.healWords(host: "devbox", cause: cause) == words)
}

/// The network came back only when it is there and wasn't when last heard: the monitor's first word is how it is.
@Test(arguments: [
    (NWPath.Status?.none, NWPath.Status.satisfied, false), (.unsatisfied, .satisfied, true),
    (.requiresConnection, .satisfied, true), (.satisfied, .satisfied, false), (.satisfied, .unsatisfied, false)
])
func theNetworkCameBack(was: NWPath.Status?, now: NWPath.Status, back: Bool) {
    #expect(HostHeal.cameBack(from: was, to: now) == back)
}

/// Tries go `spacing` apart, the first one a moment after the wake; the network coming back just after a wake leaves
/// the wake as the reason, and one an hour later is its own.
@MainActor @Test func triesGoAFewSecondsApart() {
    let heal = HostHeal(), t0 = Date()
    heal.happened(.wake, at: t0)
    #expect([heal.slot(at: t0), heal.slot(at: t0), heal.slot(at: t0 + 1)] == [3, 6, 8])
    #expect(heal.slot(at: t0 + 60) == 0)
    heal.happened(.network, at: t0 + 10)
    #expect(heal.cause == .wake && heal.round == 2)
    heal.happened(.network, at: t0 + 3600)
    #expect(heal.cause == .network)
}
