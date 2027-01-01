import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// This Mac read for its tab (`host.stats` with no host): from macOS and one local `sh`, as a server is read.
@Suite struct ThisMacStatsTests {
    /// What the script prints on a Mac: lsof's listening ports as ss's, and BSD ps.
    static let mac = """
        \u{1E}cores
        12
        \u{1E}load
        { 3.10 2.88 2.51 }
        \u{1E}iface
        en0
        \u{1E}ports
        127.0.0.1:5173 users:(("node"
        *:8080 users:(("python3"
        [::1]:5173 users:(("node"
        \u{1E}self
        900
        \u{1E}ps
            1     0 root      0.0 13000 3-10:57:50 /sbin/launchd
          400     1 dev       0.1  5000    41:00 /bin/zsh -l
          401   400 dev      14.2 412000    40:00 claude
          402   401 dev       2.2 164000    19:00 node vite dev
          900   401 dev       0.0  1000    00:01 /bin/sh -c s() { printf
          901   900 dev       0.0  1000    00:01 ps -axo pid=
        """

    @Test func aMacsPortsAndChatsComeFromItsScript() throws {
        let s = HostStatsReader.parse(Self.mac, host: "", owner: [:], pids: [400: "chat"])
        #expect(s.cores == 12 && s.load == [3.10, 2.88, 2.51])
        #expect(
            s.ports == [
                .init(port: 5173, local: true, process: "node"), .init(port: 8080, local: false, process: "python3")
            ])
        #expect(s.processCount == 4)   // the reading's own shell and its ps are left out
        let whose = Dictionary(uniqueKeysWithValues: try #require(s.processes).map { ($0.pid, $0.session) })
        #expect(whose == [1: nil, 400: "chat", 401: "chat", 402: "chat"])   // the chat's shell and all it started
    }

    /// A process is Kelp's when it runs from Kelp's folder, unless a chat runs it.
    @Test(
        arguments: [
            ("/Applications/Kelp.app/Contents/MacOS/kelpd", nil, HostStats.Process.kelpUnit),
            ("/Applications/Kelp.app/Contents/MacOS/kelp run", "chat", nil),
            ("/Applications/Kelp.app2/Contents/MacOS/other", nil, nil),
            ("/usr/bin/top", nil, nil)
        ] as [(String, String?, String?)])
    func kelpsOwnProcessesSaySo(args: String, session: String?, unit: String?) {
        var process = HostStats.Process(
            pid: 1, user: "dev", cpu: 0, memory: 0, seconds: 0, command: "x", args: args, unit: nil)
        process.session = session
        #expect(ThisMacStats.tag([process], kelp: "/Applications/Kelp.app").first?.unit == unit)
    }

    /// The network's rates, in and out, over the time between two reads of the interface's counters, which wrap at 32
    /// bits.
    @Test(
        arguments: [
            ("en0", (100, 50), (2100, 1050), 2.0, [1000.0, 500.0]),
            ("en0", (UInt32.max - 99, 0), (900, 0), 1.0, [1000.0, 0.0]),
            ("en1", (0, 0), (100, 100), 1.0, nil),
            ("en0", (0, 0), (100, 100), 0.0, nil)
        ] as [(String, (UInt32, UInt32), (UInt32, UInt32), Double, [Double]?)])
    func aMacsNetworkRates(
        iface: String, first: (UInt32, UInt32), second: (UInt32, UInt32), span: Double, rates: [Double]?
    ) {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let net = ThisMacStats.network(
            iface, (start, ["en0": first]), (start.addingTimeInterval(span), ["en0": second]))
        #expect(net.map { [$0.received, $0.sent] } == rates)
        #expect(net.map { $0.interface == iface } ?? true)
    }

    /// The real read on this Mac: every reading a server's tab shows but tmux and services, the chat's process however
    /// quiet, and the hour kept under "".
    @Test func thisMacIsReadLikeAServer() throws {
        let history = HostHistory(initialState: [:])
        let me = getpid()
        let s = ThisMacStats.read(owner: [me: "chat"], history: history)
        #expect(s.host == "" && s.connected && s.os?.hasPrefix("macOS ") == true)
        #expect((s.uptime ?? 0) > 0 && (s.cores ?? 0) > 0 && s.load?.count == 3)
        #expect((s.memory ?? 0) > 0 && (s.disk ?? 0) > 0 && s.swapTotal != nil)
        #expect(s.cpu.map { (0...100).contains($0) } ?? true)   // nil when no tick passed during the read
        #expect((s.processCount ?? 0) > 1)
        #expect(try #require(s.processes).contains { $0.pid == Int(me) && $0.session == "chat" })
        #expect(s.tmux == nil && s.failedUnits == nil && s.rebootRequired == nil)
        #expect(history.withLock { $0[""]?.count } == 1)
    }
}
