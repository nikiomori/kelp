import Darwin
import Foundation
import os

/// Slows one process of this user down: it runs a few milliseconds, then stands still for as long as makes it `slower`
/// times slower. Letting go of the brake, or `release()`, gives the process its full speed back.
public final class ProcessBrake: Sendable {
    public let pid: pid_t, slower: Int
    private let held = OSAllocatedUnfairLock(initialState: true)

    public init(_ pid: pid_t, slower: Int) {
        self.pid = pid
        self.slower = slower
        guard slower > 1, let born = ProcessUsage(pid)?.started else { return }
        // Short enough that no stop is long enough to see.
        let run: useconds_t = slower > 8 ? 2000 : 4000, stand = run * useconds_t(slower - 1)
        let thread = Thread { [held] in
            while true {
                usleep(run)
                // The process may have ended and its number gone to another one, which must not be stopped.
                guard held.withLock({ $0 }), ProcessUsage(pid)?.started == born, kill(pid, SIGSTOP) == 0 else { return }
                usleep(stand)
                kill(pid, SIGCONT)
            }
        }
        thread.qualityOfService = .userInteractive   // a late wake-up would slow the process more than asked
        thread.name = "kelp.brake"
        thread.start()
    }

    /// The process runs on at full speed, at the latest once the stop it is in is over.
    public func release() { held.withLock { $0 = false } }
    deinit { release() }
}
