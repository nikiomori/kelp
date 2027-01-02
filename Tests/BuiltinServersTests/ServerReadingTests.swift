import AppKit
import Core
import Foundation
import SwiftUI
import Testing

@testable import AppTestKit
@testable import BuiltinServers
@_spi(Window) @testable import KelpKit

/// A server's readings as its header, card and tab say them: a used amount in its total's unit, a rate, ps's percent,
/// the load averages, and orange from 90 %.
@Test func aServersReadingsAreSaidInTheirTotalsUnit() {
    let gib = 1 << 30, mib = 1 << 20
    for (n, total, said) in [
        (gib - 10 * mib, 2 * gib, "0.99 GB"), (512 * mib, 4 * gib, "0.50 GB"), (300 * mib, 900 * mib, "300.0 MB"),
        (2 << 40, 4 << 40, "2.00 TB"), (2048, 1 << 10, "2 KB")
    ] {
        #expect(ServerReading.amount(n, like: total) == said, "\(n) of \(total)")
    }
    #expect(ServerReading.used(nil, 100) == nil && ServerReading.used(5, 0) == nil)   // without both, nothing
    #expect(ServerReading.rate(999.4) == "999 B/s" && ServerReading.rate(14_000).hasSuffix("/s"))
    #expect(ServerReading.percent(0.42) == "0.4%")
    var stats = HostStats(host: "box", connected: true)
    #expect(ServerReading.load(stats) == nil)
    stats.load = [0.523, 0.4, 0.31]
    #expect(
        ServerReading.load(stats) == "0.52 0.40 0.31"
            && ServerReading.load(stats, separator: ", ") == "0.52, 0.40, 0.31")
    #expect(!ServerReading.strained(0.89) && ServerReading.strained(0.9))
}

/// A process's row: what follows its program on the command line (nothing for a kernel thread), and what it's part of —
/// its container first, else its systemd unit, a login's scope by that name.
@Test func aServersProcessSaysItsArgumentsAndWhereItRuns() {
    func process(_ args: String, unit: String? = nil, container: String? = nil) -> HostStats.Process {
        HostStats.Process(
            pid: 1, user: "root", cpu: 0, memory: 0, seconds: 0, command: "x", args: args, unit: unit,
            container: container)
    }
    for (args, rest) in [
        ("nginx: worker process", "worker process"), ("[kworker/0:1]", ""), ("/usr/bin/sleep", ""),
        ("/usr/bin/fail2ban-server -xf start", "-xf start")
    ] {
        #expect(ServerReading.arguments(process(args)) == rest, "\(args)")
    }
    for (unit, container, place) in [
        ("nginx.service", nil, "gearshape nginx"), ("session-4.scope", nil, "terminal Login session"),
        ("user@1000.scope", nil, "gearshape user@1000"), ("cron", nil, "gearshape cron"),
        ("docker.service", "web", "shippingbox web"), (nil, nil, nil)
    ] as [(String?, String?, String?)] {
        let found = ServerReading.place(process("x", unit: unit, container: container))
        #expect(found.map { "\($0.symbol) \($0.name)" } == place, "\(unit ?? "-") \(container ?? "-")")
    }
}

/// A server's line under its name and the tooltip: what it runs, or why there's nothing to say.
@MainActor @Test func aServersLineSaysWhatItRunsOrWhyNot() throws {
    #expect(serverLine(nil) == "Reading the server…")
    var stats = HostStats(host: "box", connected: false)
    #expect(serverLine(stats) == "Not connected. Opening it connects.")
    #expect(ServerHeader.details(stats) == "Not connected. Click to open the server, which connects.")
    stats.error = "Connection refused"
    #expect(
        serverLine(stats) == "Can’t reach: Connection refused" && ServerHeader.details(stats) == "Connection refused")
    stats = HostStats(host: "box", connected: true)
    (stats.os, stats.cores) = ("Ubuntu 24.04", 1)
    #expect(serverLine(stats) == "Ubuntu 24.04 · 1 core")
    (stats.cpu, stats.load, stats.memory, stats.memoryTotal) = (12.4, [0.5, 0.4, 0.3], 1 << 30, 4 << 30)
    let lines = try #require(ServerHeader.details(stats)?.split(separator: "\n").map(String.init))
    try #require(lines.count == 3, "\(lines)")
    #expect(lines[1] == "CPU 12% · load 0.50 0.40 0.30")
    #expect(lines[2].hasPrefix("Memory ") && lines[2].hasSuffix(" · 25%"), "\(lines[2])")
}

/// A machine's bars stand for its CPU, memory and disk in that order, one it hasn't read empty in its place, each as
/// tall as its share and orange from 90 %.
@MainActor
@Test(
    arguments: [
        (12, 51, 67, [0.12, 0.51, 0.67], [false, false, false]),
        (95, 51, 90, [0.95, 0.51, 0.9], [true, false, true]),
        (nil, 51, 67, [nil, 0.51, 0.67], [false, false, false]),
        (nil, nil, nil, [nil, nil, nil], [false, false, false])
    ] as [(Double?, Int?, Int?, [Double?], [Bool])])
func aMachinesBarsAreItsCPUMemoryAndDisk(cpu: Double?, memory: Int?, disk: Int?, shares: [Double?], orange: [Bool]) {
    var stats = HostStats(host: "box", connected: true)
    stats.cpu = cpu
    (stats.memory, stats.memoryTotal) = (memory, memory.map { _ in 100 })
    (stats.disk, stats.diskTotal) = (disk, disk.map { _ in 100 })
    #expect(ServerHeader.shares(stats) == shares)
    #expect(shares.map { $0.map { LoadBars.color($0, ink: .white) == .textOrange } ?? false } == orange)
    let bar = NSRect(x: 0, y: 0, width: 3, height: 12)
    for (share, tall) in [(0, 1), (0.05, 1), (0.5, 6), (1, 12), (1.2, 12)] as [(Double, CGFloat)] {
        #expect(LoadBars.fill(share, in: bar) == NSRect(x: 0, y: 0, width: 3, height: tall), "\(share)")
    }
}

/// The processes' table sorts by the column its header names, the other way on a second click, and rows that are
/// equal by that column keep one order from reading to reading, whatever order the reading came in (so rows at 0.0 %
/// don't trade places under a chosen row). One program's processes in one place are one line.
@Test func aServersProcessesSortBothWaysAndKeepTheirPlaces() {
    func process(_ pid: Int, _ command: String, cpu: Double, mb: Int = 1, container: String? = nil) -> HostStats.Process
    {
        HostStats.Process(
            pid: pid, user: "root", cpu: cpu, memory: mb << 20, seconds: pid, command: command, args: command,
            container: container)
    }
    let read = [
        process(1, "nginx", cpu: 0, container: "web"), process(2, "nginx", cpu: 2, container: "web"),
        process(3, "sshd", cpu: 5), process(4, "cron", cpu: 0), process(5, "atd", cpu: 0),
        process(6, "nginx", cpu: 1, container: "proxy")
    ]
    func names(_ by: ServerProcesses.Sort, up: Bool, _ processes: [HostStats.Process]) -> [String] {
        ServerProcesses.lines(processes, kelpOnly: false, order: .init(by: by, ascending: up)).map {
            "\($0.members[0].command)\($0.members[0].container.map { "@" + $0 } ?? "")×\($0.members.count)"
        }
    }
    let busiest = names(.cpu, up: false, read)
    #expect(busiest.prefix(3) == ["sshd×1", "nginx@web×2", "nginx@proxy×1"])
    #expect(names(.cpu, up: true, read).suffix(3) == ["nginx@proxy×1", "nginx@web×2", "sshd×1"])
    #expect(names(.command, up: true, read).first == "atd×1" && names(.command, up: false, read).first == "sshd×1")
    // cron and atd both stand at 0 %: the same order whichever way the reading lists them.
    #expect(names(.cpu, up: false, read.reversed()) == busiest && names(.cpu, up: false, read.shuffled()) == busiest)
    #expect(ServerProcesses.lines(read, kelpOnly: true, order: .init(by: .cpu, ascending: false)).isEmpty)
}

/// A folded line that grows a second process under the same id gets its triangle.
@MainActor @Test func aServersLineThatGrowsAProcessCanBeOpened() {
    let rows = ProcessTable.Coordinator(
        app: AppModel(builtins: []), order: .constant(.init(by: .cpu, ascending: false)))
    let outline = rows.outline
    outline.addTableColumn(NSTableColumn(identifier: .init("command")))
    outline.dataSource = rows
    outline.delegate = rows
    func process(_ pid: Int) -> HostStats.Process {
        HostStats.Process(pid: pid, user: "root", cpu: 0, memory: 1, seconds: 1, command: "nginx", args: "nginx")
    }
    rows.show([ServerProcesses.Line(id: "nginx", members: [process(1)])])
    #expect(!outline.isExpandable(outline.item(atRow: 0)))
    rows.show([ServerProcesses.Line(id: "nginx", members: [process(1), process(2)])])
    #expect(outline.isExpandable(outline.item(atRow: 0)))
}

/// The processes' table at the least width the page gives it shows every column whole, the last one too.
@MainActor @Test func aServersProcessesFitTheirLeastWidth() throws {
    let key = "NSTableView Columns v3 ServerProcesses", kept = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.removeObject(forKey: key)
    defer { UserDefaults.standard.set(kept, forKey: key) }
    let table = ProcessTable(
        app: AppModel(builtins: []), lines: [], order: .constant(.init(by: .cpu, ascending: false)))
    let rows = table.makeCoordinator(), scroll = table.make(rows)
    scroll.frame = NSRect(x: 0, y: 0, width: ProcessTable.least, height: 300)
    scroll.layoutSubtreeIfNeeded()
    let last = rows.outline.rect(ofColumn: rows.outline.numberOfColumns - 1)
    #expect(last.maxX <= scroll.contentView.bounds.width, "\(last.maxX) of \(ProcessTable.least)")
}

/// What a disk has left, in the total's unit, and nothing until both numbers are read.
@Test(
    arguments: [(nil, 100, nil), (3 << 30, nil, nil), (3 << 30, 4 << 30, "1.00 GB"), (5 << 30, 4 << 30, "0.00 GB")]
        as [(Int?, Int?, String?)])
func aServerSaysWhatItsDiskHasLeft(used: Int?, total: Int?, said: String?) {
    var stats = HostStats(host: "box", connected: true)
    (stats.disk, stats.diskTotal) = (used, total)
    #expect(ServerReading.free(stats) == said)
}

@Test func aServersMembershipUsesEachMarkerOnceAndKeepsTheModelOrder() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let remotes = Remotes(home: home)
    func repo(_ id: String, _ host: String, local: Bool = false) throws -> Repo {
        let folder = home.appendingPathComponent(local ? id : "remote/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(RemoteHost(host: host, path: "/srv/\(id)"))
            .write(to: folder.appendingPathComponent(RemoteHost.marker))
        return Repo(id: id, name: id, path: folder.path)
    }
    let repos = try [
        repo("z", "blue"), repo("b", "green"), repo("a", "blue"), repo("local", "blue", local: true),
        repo("bad", "-invalid")
    ]
    var reads: [String] = []
    let projects = ServerProjects(repos) { path in
        reads.append(path)
        return remotes.of(path)
    }
    #expect(projects.on["blue"]?.map(\.repo.id) == ["z", "a"])
    #expect(projects.on["blue"]?.map(\.path) == ["/srv/z", "/srv/a"])
    #expect(Set(projects.on.keys) == ["blue", "green", ""])
    // a project with no server, or one whose marker names none, is this Mac's
    #expect(projects.on[""]?.map(\.repo.id) == ["local", "bad"])
    #expect(projects.on[""]?.first?.path == (repos[3].path as NSString).abbreviatingWithTildeInPath)
    var trees = repos.map { Worktree(id: "w-" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
    func chat(_ id: String, _ workspace: String?, agent: String = "codex", status: AgentStatus = .idle) -> Session {
        Session(id: id, worktreeId: workspace, cwd: "/", command: agent, agent: agent, status: status)
    }
    let sessions = [
        chat("first", "w-a"), chat("terminal", "w-z", agent: "shell"), chat("second", "w-z"),
        chat("finished", "w-a", status: .exited), chat("third", "w-b"), chat("orphan", nil), chat("here", "w-local")
    ]
    func agents(_ host: String) -> [String] {
        let screens = projects.screens(in: trees)
        return ServerProjects.agents(in: screens[host] ?? [], among: sessions).map(\.id)
    }
    #expect(agents("blue") == ["first", "second"])
    #expect(agents("green") == ["third"])
    #expect(agents("") == ["here"])
    trees[0].repoId = "b"
    #expect(agents("green") == ["second", "third"])
    #expect(reads == repos.map(\.path))   // switching host and reassigning a workspace never checked the disk
}

/// A host's card says when the host has no tmux, as its login shell finds commands; nothing until the host has said.
@MainActor
@Test(
    arguments: [
        (nil, nil), (["codex"], "No tmux here: agents stop when the connection drops."), (["codex", "tmux"], nil)
    ] as [([String]?, String?)])
func aHostWithoutTmuxSaysSoOnItsCard(found: [String]?, line: String?) {
    let app = AppModel(builtins: [])
    if let found { app.availability.heard("box", found) }
    #expect(tmuxLine(app, "box") == line)
}

/// This Mac reads itself: its system, how long it has been up, memory, swap and the startup disk at once, each within its
/// total, and the CPU share from the second read on (it needs two).
@Test func thisMacReadsItsOwnLoad() {
    var here = ThisMacLoad()
    let first = here.read(), second = here.read()
    #expect(first.connected && first.cpu == nil)
    for stats in [first, second] {
        #expect((stats.memory ?? 0) > 0 && (stats.memory ?? 0) <= (stats.memoryTotal ?? 0))
        #expect((stats.disk ?? 0) > 0 && (stats.disk ?? 0) <= (stats.diskTotal ?? 0))
        #expect((stats.swap ?? 0) <= (stats.swapTotal ?? 0) && stats.swapTotal != nil)
        #expect(stats.os?.hasPrefix("macOS ") == true && (stats.uptime ?? 0) > 0)
    }
    #expect(second.cpu.map { (0...100).contains($0) } ?? true)   // nil when no tick passed between the reads
}

/// This Mac's tab: a port shows its address from the start, which opens beside you, and says under it who reaches it;
/// a server's waits for Forward. With no agents, the column says where there are none.
@MainActor
@Test(
    arguments: [
        ("", "localhost:5173", "Only this Mac", nil, "No agents on this Mac now."),
        ("kale", nil, nil, "Forward", "No agents on kale now.")
    ] as [(String, String?, String?, String?, String)])
func aPortOnThisMacOpensWhereItIs(host: String, link: String?, detail: String?, button: String?, none: String) {
    let app = AppModel(builtins: [])
    var stats = HostStats(host: host, connected: true)
    stats.ports = [.init(port: 5173, local: true, process: "node")]
    let sections = ServerSide(app: app, host: host, stats: stats).sections
    let port = sections.first { $0.id == "ports" }?.rows.first
    #expect(port?.link?.title == link && port?.detail == detail && port?.button?.title == button)
    #expect(sections.first { $0.id == "agents" }?.note == none)
}
