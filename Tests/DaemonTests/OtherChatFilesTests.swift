import AgentData
import Agents
import Core
import Foundation
import SQLite3
import Testing

@testable import Daemon

// Which file a Grok's or an Antigravity's chat is read from.

@Test func aGrokReadsItsOwnUpdatesHereAndOnAHost() throws {
    let root = tmp(), id = UUID().uuidString.lowercased()
    let folder = root.appendingPathComponent("sessions/%2Fp/\(id)"),
        file = folder.appendingPathComponent("updates.jsonl")
    try Paths.ensure(folder)
    try Data("mine\n".utf8).write(to: file)
    func session(_ argv: [String]) -> Session { Session(cwd: "/p", command: "grok", agent: "grok", argv: argv) }
    let sessions = root.appendingPathComponent("sessions")
    for flag in ["--session-id", "--resume"] {
        let mine = session(["grok", flag, id])
        #expect(
            Conversations.grokFile(of: mine, root: sessions).flatMap { Paths.real($0.path) } == Paths.real(file.path))
        let script = try #require(Conversations.grokTailScript(mine))
        let read = try Subprocess.output(["/bin/sh", "-c", script], cwd: "/", env: ["GROK_HOME": root.path])
        #expect(read == Data("mine\n".utf8))
    }
    // One that wasn't asked anything yet doesn't show the chat beside it.
    #expect(Conversations.grokFile(of: session(["grok", "--session-id", UUID().uuidString]), root: sessions) == nil)
    // Only an id goes into the host's shell, and nothing from the prompt.
    #expect(Conversations.grokTailScript(session(["grok", "--resume", "$(id)"])) == nil)
    #expect(Conversations.grokTailScript(session(["grok", "--", "--resume", id])) == nil)
}

/// Antigravity's own chat among the databases it has open: not a subagent's, though that was written to last.
@Test func anAntigravityReadsTheChatItHasOpen() throws {
    let folder = tmp().appendingPathComponent("antigravity-cli/conversations")
    try Paths.ensure(folder)
    func database(root: String?, age: Double) throws -> URL {
        let id = UUID().uuidString.lowercased(), url = folder.appendingPathComponent(id + ".db")
        let data = [UInt8(6 << 3 | 2), 36] + Array((root ?? id).utf8)
        let blob = data.map { String(format: "%02x", $0) }.joined()
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(url.path, &handle) == SQLITE_OK)
        let sql =
            "CREATE TABLE trajectory_metadata_blob (id TEXT, data BLOB); INSERT INTO trajectory_metadata_blob VALUES ('main', X'\(blob)');"
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        try FileManager.default.setAttributes([.modificationDate: Date() - age], ofItemAtPath: url.path)
        return url
    }
    let mine = try database(root: nil, age: 30), helper = try database(root: UUID().uuidString.lowercased(), age: 5)
    _ = try database(root: nil, age: 1)   // another Antigravity's
    let p = Process(), inputs = try [mine, helper].map { try FileHandle(forReadingFrom: $0) }
    defer { for input in inputs { try? input.close() } }
    p.executableURL = URL(fileURLWithPath: "/bin/sleep")
    p.arguments = ["60"]
    p.standardInput = inputs[0]
    p.standardError = inputs[1]
    try p.run()
    defer {
        p.terminate()
        p.waitUntilExit()
    }
    let open = Conversations.openFiles(pid: p.processIdentifier) { $0.hasSuffix(".db") }
    #expect(Set(open.map(\.lastPathComponent)) == Set([mine, helper].map(\.lastPathComponent)))
    let session = Session(cwd: "/p", command: "agy", agent: "antigravity", pid: p.processIdentifier, argv: ["agy"])
    let read = Conversations.antigravityFile(of: session, open: open)
    #expect(read?.lastPathComponent == mine.lastPathComponent)
    #expect(Conversations.antigravityFile(of: session, open: []) == nil)   // nothing asked yet
}

/// A database's newest rows go to its WAL, over its older ones, so its size alone doesn't say that it changed.
@Test func aRowWrittenOverAnOlderOneIsSeen() throws {
    let file = tmp().appendingPathComponent("a.db"), wal = URL(fileURLWithPath: file.path + "-wal")
    #expect(ChatFile.version(of: file).isEmpty)
    try Data("rows".utf8).write(to: file)
    try Data("one".utf8).write(to: wal)
    let before = ChatFile.version(of: file)
    try Data("two".utf8).write(to: wal)
    try FileManager.default.setAttributes([.modificationDate: Date() + 5], ofItemAtPath: wal.path)
    #expect(!before.isEmpty && ChatFile.version(of: file) != before)
}
