import AppKit
import Core
import Foundation
import Network
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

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

/// A host that doesn't answer until told to, and when it was asked.
@MainActor private final class StandIn {
    var asked: [Date] = [], away = true
}

/// A terminal on screen whose host dropped keeps trying by itself, no wake needed, the pauses growing between tries
/// that fail; meanwhile its bar names the host and ssh's reason, counts down, and offers Reconnect. Once the host
/// answers, it attaches again. One out of sight doesn't try: it attaches when it is shown. Nothing ends a terminal's
/// `kelp attach` here: as in the app, it streams on when its session ends, and only the record says that the host
/// dropped after the terminal attached.
@MainActor @Test func aTerminalOnScreenKeepsTryingAndSaysWhyItCant() async throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.connected = true
    let heal = HostHeal.of(app)
    heal.spacing = 0.05
    heal.pauses = [0.2, 0.4, 0.6]
    let devbox = StandIn()
    heal.ask = { host in
        devbox.asked.append(Date())
        let error = "ssh: connect to host devbox port 22: Operation timed out"
        return HostStats(host: host, connected: !devbox.away, error: devbox.away ? error : nil)
    }
    var lost = try lostOnHost(app, id: "heal1")
    let shown = PaneView(session: lost, app: app)
    let hidden = PaneView(session: try lostOnHost(app, id: "heal2"), app: app)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView?.addSubview(shown)
    lost.status = .idle   // the tab's own attach woke it, and the host was still away
    lost.status = .exited
    app.upsert(lost)
    shown.update(lost)
    hidden.letGo()
    #expect(!shown.attached)
    var bars: Set<String> = []
    #expect(
        try await waitFor(10) {
            if !shown.restartButton.isHidden { bars.insert(shown.endedLabel.stringValue) }
            return devbox.asked.count >= 4   // a fifth may come between two looks on a busy Mac
        })
    // The countdown's own words are `theBarSaysWhyItCantReachTheHost`'s: these pauses round to 0 or 1 s.
    #expect(bars.contains { $0.hasPrefix("Can’t reach devbox: Operation timed out. Trying again in ") }, "\(bars)")
    #expect(!bars.contains { $0.hasPrefix("Connection lost") } && !shown.attached)
    let pauses = zip(devbox.asked.dropFirst(), devbox.asked).map { $0.timeIntervalSince($1) }
    #expect(zip(pauses, heal.pauses).allSatisfy { $0 >= $1 - 0.05 }, "\(pauses)")
    devbox.away = false
    #expect(try await waitFor(10) { shown.attached })   // the host answers: the terminal attaches again
    #expect(shown.endedLabel.stringValue == "Reconnecting to devbox…" && shown.restartButton.isHidden)
    #expect(hidden.heal.tries == 0 && hidden.heal.due == nil && !hidden.attached)
}

/// The bar's words while a terminal waits for its turn say what set it off.
@Test(arguments: [
    (HostHeal.Cause.wake, "Reconnecting to devbox… (after the Mac woke)"), (.network, "Reconnecting to devbox…")
])
@MainActor func theBarSaysWhyItReconnects(cause: HostHeal.Cause, words: String) {
    #expect(PaneView.healWords(host: "devbox", cause: cause) == words)
}

/// Between tries the bar quotes ssh's reason, as ssh says it, and counts down; without one it says only the connection
/// is lost.
@Test(arguments: [
    (
        "ssh: connect to host devbox port 22: Operation timed out",
        "Can’t reach devbox: Operation timed out. Trying again in 30 s."
    ),
    (
        "ssh: connect to host devbox port 22: Connection refused",
        "Can’t reach devbox: Connection refused. Trying again in 30 s."
    ),
    (
        "ssh: Could not resolve hostname devbox: nodename nor servname provided, or not known",
        "Can’t reach devbox: Could not resolve hostname devbox. Trying again in 30 s."
    ),
    (
        "git@devbox: Permission denied (publickey).",
        "Can’t reach devbox: git@devbox: Permission denied (publickey). Trying again in 30 s."
    ),
    ("ssh timed out", "Can’t reach devbox: ssh timed out. Trying again in 30 s."),
    (nil, "Connection lost. Trying again in 30 s.")
])
@MainActor func theBarSaysWhyItCantReachTheHost(said: String?, words: String) {
    #expect(PaneView.waitWords(host: "devbox", reason: said.map(PaneView.sshWords), seconds: 30) == words)
}

/// After a try that failed the next goes 10 s later, then 30 s, then every minute.
@Test(arguments: [(1, 10.0), (2, 30), (3, 60), (9, 60)])
@MainActor func thePausesGrowToAMinute(tries: Int, pause: TimeInterval) {
    #expect(HostHeal().pause(after: tries) == pause)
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
