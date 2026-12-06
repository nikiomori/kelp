import AppKit
import KelpKit
import Network
import Observation

/// The Mac woke or the network came back: for a minute, terminals on an SSH host whose connection dropped attach again
/// by themselves if they are on screen (`PaneView.healIfDue`), each a few seconds after the one before. One out of
/// sight attaches again when it is shown, as it always has, so nothing wakes that isn't looked at.
@MainActor @Observable
final class HostHeal {
    static func of(_ app: AppModel) -> HostHeal { app.part { HostHeal() } }
    enum Cause { case wake, network }
    /// A new number each time the Mac wakes or the network comes back: the panes on a host follow it.
    private(set) var round = 0
    /// What opened the minute. The network coming back just after a wake leaves it the wake.
    @ObservationIgnored private(set) var cause = Cause.wake
    /// Until when a terminal whose host dropped tries again by itself. ssh hears that a connection died in the sleep
    /// only once its keep-alives go unanswered (30 s), so a terminal can lose its host well after the wake.
    @ObservationIgnored private var until = Date.distantPast
    /// How far apart the tries go (tests make it short).
    @ObservationIgnored var spacing: TimeInterval = 3
    /// How many times a terminal tries in a round before its bar offers Reconnect again, and how long a round lasts.
    static let tries = 2, window: TimeInterval = 60
    @ObservationIgnored private var next = Date.distantPast
    @ObservationIgnored private var network: NWPath.Status?
    @ObservationIgnored private var monitor: NWPathMonitor?

    init() {}   // the app's own (`of`); tests make theirs

    var isOpen: Bool { Date() < until }

    /// The Mac woke, or the network came back. The first try goes a moment later, once the network is up.
    func happened(_ cause: Cause, at now: Date = Date()) {
        if now >= until { self.cause = cause }
        until = now + Self.window
        next = now + spacing
        round += 1
    }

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
