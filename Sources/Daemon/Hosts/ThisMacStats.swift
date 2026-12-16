import Core
import Darwin
import Foundation

/// This Mac's readings for its tab (`host.stats` with no host): what `ThisMacLoad` reads from macOS, and from one local
/// `sh` the load, the processes, the ports something listens on and Docker's containers, as a server's script reads
/// them. A process is a chat's when it runs under that chat's PTY, and Kelp's own when it runs from Kelp's bundle.
enum ThisMacStats {
    /// Sections as in `HostStatsReader.script`. Only the user's own listening processes are named (lsof sees no
    /// further without root), and a Docker that hangs is given 2 s.
    static let script = [
        #"s() { printf '\036%s\n' "$1"; }"#,
        "s cores; sysctl -n hw.ncpu",
        "s load; sysctl -n vm.loadavg",
        #"s iface; route -n get default 2>/dev/null | awk '/interface:/ {print $2}'"#,
        "sleep 0.3",   // the network's rates are over the script's time: never too short to count
        #"s ports; lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $9, "users:((\"" $1 "\""}'"#,
        "s docker; command -v docker >/dev/null 2>&1 && perl -e 'alarm 2; exec @ARGV' docker ps --no-trunc "
            + #"--format '{{.ID}}\t{{.Names}}\t{{.Ports}}' 2>/dev/null"#,
        "s self; echo $$",
        "s ps; ps -axo pid=,ppid=,user=,pcpu=,rss=,etime=,args= 2>/dev/null",
        "exit 0"
    ].joined(separator: "\n")

    /// Reads this Mac. `owner` maps a pid to the live chat whose PTY it runs under. The CPU share and the network's
    /// rates are over the time the script takes.
    static func read(owner: [Int32: String], history: HostHistory) -> HostStats {
        var here = ThisMacLoad()
        _ = here.read()
        let before = (at: Date(), bytes: counters())
        let out = Log.session.attempt("reading this Mac") {
            try Subprocess.run(
                ["/bin/sh", "-c", script], cwd: NSHomeDirectory(),
                env: ProcessInfo.processInfo.environment.merging(["PATH": LoginPath.value + ":/usr/sbin:/sbin"]) {
                    _, path in path
                },
                timeLimit: 25, limit: 4 << 20)
        }
        let text = out.map { String(decoding: $0.stdout, as: UTF8.self) } ?? ""
        var stats = HostStatsReader.parse(
            text, host: "", owner: [:], pids: Dictionary(owner.map { (Int($0.key), $0.value) }) { a, _ in a })
        let mac = here.read()
        (stats.cpu, stats.os, stats.uptime) = (mac.cpu, mac.os, mac.uptime)
        (stats.memory, stats.memoryTotal, stats.swap, stats.swapTotal) =
            (mac.memory, mac.memoryTotal, mac.swap, mac.swapTotal)
        (stats.disk, stats.diskTotal) = (mac.disk, mac.diskTotal)
        stats.cores = stats.cores ?? mac.cores
        stats.network = section("iface", of: text).first.flatMap { network($0, before, (Date(), counters())) }
        (stats.tmux, stats.failedUnits, stats.rebootRequired) = (nil, nil, nil)
        stats.processes = stats.processes.map { tag($0, kelp: kelpFolder) }
        HostStatsReader.remember(stats, in: history)
        return stats
    }

    /// Where Kelp runs from: its app (…/Kelp.app), or the build folder of a build that isn't one.
    static var kelpFolder: String {
        let folder = (Bundle.main.executablePath.map { ($0 as NSString).deletingLastPathComponent }) ?? ""
        guard let app = folder.range(of: ".app/") else { return folder }
        return String(folder[..<app.lowerBound]) + ".app"
    }

    /// Marks the processes that run from `kelp` (the app, its daemon and helpers) as Kelp's, unless a chat runs them.
    static func tag(_ processes: [HostStats.Process], kelp: String) -> [HostStats.Process] {
        processes.map { process in
            var process = process
            if process.session == nil, !kelp.isEmpty, process.args.hasPrefix(kelp + "/") {
                process.unit = HostStats.Process.kelpUnit
            }
            return process
        }
    }

    /// The bytes a second in and out on `iface` between two reads of its counters. They are 32-bit and wrap, which
    /// the subtraction allows for within one wrap.
    static func network(
        _ iface: String, _ first: (at: Date, bytes: [String: (UInt32, UInt32)]),
        _ second: (at: Date, bytes: [String: (UInt32, UInt32)])
    ) -> HostStats.Network? {
        let span = second.at.timeIntervalSince(first.at)
        guard span > 0.05, let a = first.bytes[iface], let b = second.bytes[iface] else { return nil }
        return HostStats.Network(
            interface: iface, received: Double(b.0 &- a.0) / span, sent: Double(b.1 &- a.1) / span)
    }

    /// Each interface's bytes received and sent since it came up.
    static func counters() -> [String: (UInt32, UInt32)] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [:] }
        defer { freeifaddrs(first) }
        var out: [String: (UInt32, UInt32)] = [:]
        var next = first
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self).pointee
            else { continue }
            out[String(cString: entry.ifa_name)] = (data.ifi_ibytes, data.ifi_obytes)
        }
        return out
    }

    private static func section(_ name: String, of text: String) -> [String] {
        for chunk in text.components(separatedBy: "\u{1E}").dropFirst() {
            let lines = chunk.split(whereSeparator: \.isNewline).map(String.init)
            if lines.first == name { return Array(lines.dropFirst()) }
        }
        return []
    }
}
