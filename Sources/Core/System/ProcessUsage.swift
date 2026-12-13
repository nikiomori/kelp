import Darwin

/// What one process of this user has used, as the system counts it.
public struct ProcessUsage: Sendable {
    /// Its CPU time, in mach ticks (as `mach_absolute_time` counts), and its memory footprint in bytes.
    public let cpu: UInt64, bytes: UInt64
    /// When it started, which tells it from a later process with the same number.
    public let started: UInt64

    /// Nil when there is no such process of this user.
    public init?(_ pid: pid_t) {
        var info = rusage_info_v2()
        let read = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard read == 0 else { return nil }
        cpu = info.ri_user_time + info.ri_system_time
        bytes = info.ri_phys_footprint
        started = info.ri_proc_start_abstime
    }
}
