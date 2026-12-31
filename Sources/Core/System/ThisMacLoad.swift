import Darwin
import Foundation
import IOKit.ps

extension HostStats.Process {
    /// What this Mac's processes that run from Kelp's own app are part of (`unit`).
    public static let kelpUnit = "Kelp"
}

/// This Mac's readings, read here rather than over ssh: the busy share of all cores since the last read, memory in use
/// as Activity Monitor counts it (app memory, wired and compressed), swap, and the startup disk's used space as Finder
/// counts it (purgeable space is free). The sidebar's heading reads them every 10 s; the This Mac tab gets them from
/// the daemon (`ThisMacStats`), with its processes.
public struct ThisMacLoad {
    private var ticks: (busy: UInt64, all: UInt64)?

    public init() {}

    /// The readings now. The first read has no CPU share: that needs two reads.
    public mutating func read() -> HostStats {
        var stats = HostStats(host: "", connected: true)
        stats.cpu = cpu()
        (stats.memory, stats.memoryTotal) = Self.memory()
        (stats.swap, stats.swapTotal) = Self.swap()
        (stats.disk, stats.diskTotal) = Self.disk()
        stats.cores = ProcessInfo.processInfo.activeProcessorCount
        let version = ProcessInfo.processInfo.operatingSystemVersion
        stats.os = "macOS \(version.majorVersion).\(version.minorVersion)"
        stats.uptime = Self.uptime()
        return stats
    }

    /// Whether this Mac runs on a battery, so its heading and tab show a laptop rather than a desktop.
    public static var isLaptop: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        return !sources.isEmpty
    }

    /// The symbol for this Mac: a laptop or a desktop.
    public static var symbol: String { isLaptop ? "laptopcomputer" : "desktopcomputer" }

    /// Whether this Mac has all the work it gets through.
    public static var isBusy: Bool {
        var load = 0.0, pressure: Int32 = 1, size = MemoryLayout<Int32>.size
        getloadavg(&load, 1)
        sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0)
        return isBusy(load: load, cores: ProcessInfo.processInfo.activeProcessorCount, pressure: pressure)
    }
    /// Over the last minute twice as many threads wanted to run as there are cores, or macOS says that memory is short
    /// (1 is normal, 2 a warning, 4 critical).
    static func isBusy(load: Double, cores: Int, pressure: Int32) -> Bool {
        load > Double(cores * 2) || pressure > 1
    }

    private mutating func cpu() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = UInt64(user) + UInt64(system) + UInt64(nice), all = busy + UInt64(idle)
        defer { ticks = (busy, all) }
        guard let ticks, all > ticks.all, busy >= ticks.busy else { return nil }
        return Double(busy - ticks.busy) / Double(all - ticks.all) * 100
    }

    private static func memory() -> (Int?, Int?) {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = Int(ProcessInfo.processInfo.physicalMemory)
        guard result == KERN_SUCCESS else { return (nil, total) }
        let pages =
            Int(vm.internal_page_count) - Int(vm.purgeable_count) + Int(vm.wire_count) + Int(vm.compressor_page_count)
        return (pages * Int(getpagesize()), total)
    }

    /// Swap in use and the swap files' size, which macOS grows as it needs them.
    private static func swap() -> (Int?, Int?) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return (nil, nil) }
        return (Int(usage.xsu_used), Int(usage.xsu_total))
    }

    /// Seconds since this Mac started, sleep included.
    private static func uptime() -> Double? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        return Date().timeIntervalSince1970 - Double(boot.tv_sec)
    }

    private static func disk() -> (Int?, Int?) {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        do {
            let values = try URL(fileURLWithPath: "/").resourceValues(forKeys: keys)
            guard let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacityForImportantUsage
            else { return (nil, nil) }
            return (total - Int(free), total)
        } catch {
            return (nil, nil)   // no reading of the disk: the heading leaves it out
        }
    }
}
