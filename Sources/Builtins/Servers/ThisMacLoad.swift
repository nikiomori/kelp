import Core
import Darwin
import Foundation
import IOKit.ps

/// This Mac's readings for its heading in the sidebar, read here rather than over ssh: the busy share of all cores
/// since the last read, memory in use as Activity Monitor counts it (app memory, wired and compressed), and the startup
/// disk's used space as Finder counts it (purgeable space is free).
struct ThisMacLoad {
    private var ticks: (busy: UInt64, all: UInt64)?

    /// The readings now. The first read has no CPU share: that needs two reads.
    mutating func read() -> HostStats {
        var stats = HostStats(host: "", connected: true)
        stats.cpu = cpu()
        (stats.memory, stats.memoryTotal) = Self.memory()
        (stats.disk, stats.diskTotal) = Self.disk()
        stats.cores = ProcessInfo.processInfo.activeProcessorCount
        return stats
    }

    /// Whether this Mac runs on a battery, so its heading shows a laptop rather than a desktop.
    static var isLaptop: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        return !sources.isEmpty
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
