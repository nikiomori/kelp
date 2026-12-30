import AppKit
import Core
import KelpKit
import Network
import Observation

/// How terminals on an SSH host whose connection dropped try again while they are on screen (`PaneView.healIfDue`):
/// their tries go a few seconds apart, the pause after a failed one grows, and when the Mac wakes or the network comes
/// back they try again soon. One out of sight attaches again when it is shown, as it always has, so nothing wakes that
/// isn't looked at.
@MainActor @Observable
final class HostHeal {
    static func of(_ app: AppModel) -> HostHeal {
        app.part { HostHeal { [weak app] in await app?.quiet(HostStatsRead(host: $0, connect: true)) } }
    }
    enum Cause { case wake, network }
    /// A new number each time the Mac wakes or the network comes back: the panes on a host follow it.
    private(set) var round = 0
    /// What opened the minute after the last round. The network coming back just after a wake leaves it the wake.
    @ObservationIgnored private(set) var cause = Cause.wake
    /// Until when the bar names the round's cause.
    @ObservationIgnored private var until = Date.distantPast
    /// How far apart the tries go (tests make it short).
    @ObservationIgnored var spacing: TimeInterval = 3
    /// How long a round lasts, and how long a connection must have held for the tries to start over when it drops.
    static let window: TimeInterval = 60
    /// The pauses after the first failed try, the second, and every one after (tests make them short).
    @ObservationIgnored var pauses: [TimeInterval] = [10, 30, 60]
    /// How long a terminal that attached has to wake its session before the try counts as failed (tests make it short).
    @ObservationIgnored var patience: TimeInterval = 5
    /// Asks ssh whether a host answers, dialling it when no connection is open: `host.stats`, whose error is ssh's last
    /// line. ssh's options say BatchMode, so a host that wants a password fails here and Reconnect is its way in.
    @ObservationIgnored var ask: @MainActor (String) async -> HostStats?
    @ObservationIgnored private var next = Date.distantPast
    @ObservationIgnored private var network: NWPath.Status?
    @ObservationIgnored private var monitor: NWPathMonitor?

    /// The app's own asks kelpd (`of`); tests make theirs.
    init(ask: @escaping @MainActor (String) async -> HostStats? = { _ in nil }) { self.ask = ask }

    var isOpen: Bool { Date() < until }

    /// The Mac woke, or the network came back. The first try goes a moment later, once the network is up.
    func happened(_ cause: Cause, at now: Date = Date()) {
        if now >= until { self.cause = cause }
        until = now + Self.window
        next = now + spacing
        round += 1
    }

    /// Returns the pause before a terminal's next try after `tries` of its tries failed.
    func pause(after tries: Int) -> TimeInterval { pauses[min(max(tries, 1), pauses.count) - 1] }

    /// Returns how long the next try waits: `spacing` after the one before, of any terminal.
    func slot(at now: Date = Date()) -> TimeInterval {
        let at = max(now, next)
        next = at + spacing
        return at.timeIntervalSince(now)
    }

    /// Whether the network came back: it is there now and wasn't when last heard. The first word says only how it is.
    nonisolated static func cameBack(from was: NWPath.Status?, to now: NWPath.Status) -> Bool {
        was != nil && was != .satisfied && now == .satisfied
    }

    /// Starts listening for wakes and the network, once, when the first terminal on a host is made.
    func watch() {
        guard monitor == nil else { return }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.happened(.wake) }   // AppKit posts it on the main queue, as asked
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let status = path.status
            Task { @MainActor in self?.heard(status) }
        }
        monitor.start(queue: DispatchQueue(label: "kelp.network"))
        self.monitor = monitor
    }

    func heard(_ status: NWPath.Status) {
        if Self.cameBack(from: network, to: status) { happened(.network) }
        network = status
    }
}
