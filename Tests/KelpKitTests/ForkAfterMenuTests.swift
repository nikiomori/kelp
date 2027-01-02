import AppKit
import Core
import Foundation
import TestSupport
import Testing
import os

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// The chat's menu offers Fork After only once the chat turns out to have an earlier turn, each named by its prompt,
/// and no more than the last 20.
@MainActor
@Test(arguments: [
    (
        #"[{"id":"a2","prompt":"Back off"},{"id":"a1","prompt":"Add a retry","at":788000000}]"#,
        ["“Back off”", "“Add a retry”"]
    ),
    ("[]", []),
    (
        "[" + (1...25).map { #"{"id":"a\#($0)","prompt":"Ask \#($0)"}"# }.joined(separator: ",") + "]",
        (1...20).map { "“Ask \($0)”" }
    )
])
func forkAfterListsTheChatsEarlierTurns(answer: String, titles: [String]) async throws {
    _ = testHome
    _ = NSApplication.shared
    let path = tmp().path + "/kelp-fork-\(getpid()).sock", server = try Unix.listen(path)
    defer {
        close(server)
        unlink(path)
    }
    let answered = OSAllocatedUnfairLock(initialState: false)
    Thread.detachNewThread {   // until the app's client hangs up (the test's end)
        let fd = accept(server, nil, nil)
        defer { close(fd) }
        var lines = LineBuffer(), buf = [UInt8](repeating: 0, count: 65536)
        while case let n = read(fd, &buf, buf.count), n > 0 {
            for line in lines.append(Data(buf[0..<n])) {
                guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = m["id"] as? Int,
                    m["method"] as? String == SessionForkPoints.name
                else { continue }
                _ = Unix.writeAll(fd, Data((#"{"jsonrpc":"2.0","id":\#(id),"result":\#(answer)}"# + "\n").utf8))
                answered.withLock { $0 = true }
            }
        }
    }
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let client = try RPCClient(socket: path)
    defer { client.close() }
    app.daemon.use(client)
    let menu = NSMenu()
    AgentActions(app).addFork(to: menu, "s")
    #expect(menu.items.map(\.title) == ["Fork Chat", "Fork After"])
    let item = try #require(menu.items.last)
    #expect(item.isHidden)
    #expect(try await waitFor(30) { answered.withLock { $0 } && (titles.isEmpty || !item.isHidden) })
    #expect(item.isHidden == titles.isEmpty)
    #expect(item.submenu?.items.map { $0.title.prefix { $0 != "\t" } }.map(String.init) == titles)
}

/// The other agents' copies are made on this Mac, where a server's conversations aren't.
@MainActor @Test func onAServerOnlyClaudeCodeForks() throws {
    _ = testHome
    let folder = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/fork-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: folder.appendingPathComponent(RemoteHost.marker))
    let app = AppModel(builtins: [])
    app.worktrees = [
        Worktree(id: "far", repoId: "r", branch: "main", path: folder.path),
        Worktree(id: "near", repoId: "n", branch: "main", path: "/tmp")
    ]
    for (agent, near, far) in [
        ("claude", true, true), ("codex", true, false), ("pi", true, false), ("grok", true, false),
        ("crush", false, false), ("droid", false, false)
    ] {
        for (place, forks) in [("near", near), ("far", far)] {
            app.sessions = [Session(id: "s", worktreeId: place, cwd: "/tmp", command: agent, agent: agent)]
            #expect(AgentActions(app).canFork("s") == forks, "\(agent), \(place)")
        }
    }
}
