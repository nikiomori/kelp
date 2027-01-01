import AgentData
import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

@Test func ompPhoneReadsTheOpenTranscriptNotAnotherChatInTheWorkspace() throws {
    let folder = tmp(), executable = folder.appendingPathComponent("omp")
    let name = "2026-11-27T00-12-15-001Z_\(UUID().uuidString.lowercased()).jsonl"
    let file = folder.appendingPathComponent(name)
    try Data("mine".utf8).write(to: file)
    let neighbor = folder.appendingPathComponent("2026-11-27T00-12-16-001Z_\(UUID().uuidString.lowercased()).jsonl")
    try Data("other chat".utf8).write(to: neighbor)
    // Give the process a real descriptor and the same executable name, without starting an agent or using its home. A
    // link, as macOS kills a copy of its own programs.
    try FileManager.default.createSymbolicLink(atPath: executable.path, withDestinationPath: "/bin/sleep")
    let p = Process(), input = try FileHandle(forReadingFrom: file)
    defer { try? input.close() }
    p.executableURL = executable
    p.arguments = ["60"]
    p.standardInput = input
    try p.run()
    defer {
        p.terminate()
        p.waitUntilExit()
    }
    let session = Session(cwd: folder.path, command: "omp", agent: "omp", argv: ["omp"])
    let script = try #require(Conversations.piTailScript(session, localPID: p.processIdentifier))
    #expect(try Subprocess.output(["/bin/sh", "-c", script], cwd: folder.path) == Data("mine".utf8))
    let running = Session(cwd: folder.path, command: "omp", agent: "omp", pid: p.processIdentifier, argv: ["omp"])
    #expect(Conversations.piFile(of: running, runs: true, root: nil)?.lastPathComponent == name)
    #expect(p.isRunning)
    #expect(Conversations.piTailScript(session, localPID: nil) == nil)
}

/// oh-my-pi holds a new chat's file open only from what it writes after its first answer. Till then its note for its
/// terminal names the file, unless it's one from before, when its terminal's name was another's.
@Test func aNewOhMyPiIsFoundByItsNote() async throws {
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let agent = tmp(), file = tmp().appendingPathComponent("mine.jsonl")
    let pid = try #require(try await c.call(SessionCreate(cwd: root.path, command: "exec cat")).pid)
    #expect(try await waitFor(20) { Subprocess.terminal(pid) != nil })   // it opens it as it starts
    let device = dev_t(try #require(Subprocess.terminal(pid)))
    let note = agent.appendingPathComponent("terminal-sessions/" + String(cString: devname(device, S_IFCHR)))
    try Paths.ensure(note.deletingLastPathComponent())
    func found() -> URL? {
        let session = Session(cwd: root.path, command: "omp", agent: "omp", pid: pid, argv: ["omp"])
        return Conversations.piFile(of: session, runs: true, root: agent.appendingPathComponent("sessions"))
    }
    #expect(found() == nil)
    try Data("\(root.path)\n\(file.path)\n".utf8).write(to: note)
    #expect(found() == nil)   // it hasn't answered yet
    try Data("{}".utf8).write(to: file)
    #expect(found()?.path == file.path)
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: note.path)
    #expect(found() == nil)
}

@Test func piPhoneReadsPinnedSessionsAndHandoffs() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let folder = tmp(), file = folder.appendingPathComponent("hand-off ' example.jsonl")
    try Data(#"{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"The answer"}]}}"#.utf8)
        .write(to: file)
    for (agent, flag) in [("pi", "--session"), ("omp", "--resume")] {
        let session = Session(cwd: folder.path, command: agent, agent: agent, argv: [agent, flag, file.path])
        let fields = await d.sessions.phone.conversationFields(of: session)
        #expect(fields["turns"]?.array?.first?["text"]?.string == "The answer")
        #expect(fields["lastReply"] == .null)
    }
    let hostname = "omp-" + UUID().uuidString
    let remote = try await remoteProject(c, host: hostname)
    let remoteSession = Session(
        cwd: remote.repo.path, command: "omp", agent: "omp", argv: ["omp", "--resume", file.path])
    let fields = await d.sessions.phone.conversationFields(of: remoteSession)
    #expect(fields["turns"]?.array?.first?["text"]?.string == "The answer")
    let down = URL(fileURLWithPath: localSSH).deletingLastPathComponent().appendingPathComponent("down-" + hostname)
    try Data().write(to: down)
    #expect(await d.sessions.phone.conversationFields(of: remoteSession) == ["lastReply": .null])

    let id = UUID().uuidString.lowercased(), root = tmp()
    let dir = root.appendingPathComponent("sessions/--project--")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("expected".utf8).write(to: dir.appendingPathComponent("time_\(id).jsonl"))
    let session = Session(cwd: "/project", command: "pi", agent: "pi", argv: ["pi", "--session-id", id])
    let script = try #require(Conversations.piTailScript(session, localPID: nil))
    #expect(
        try Subprocess.output(["/bin/sh", "-c", script], cwd: "/", env: ["PI_CODING_AGENT_DIR": root.path])
            == Data("expected".utf8))
}

/// A pi that hasn't been asked anything has no file yet: the chat beside it, in the same folder, isn't its own.
@Test func aNewPiDoesntShowTheChatBesideIt() throws {
    let root = tmp(), cwd = tmp(), mine = UUID().uuidString.lowercased(), other = UUID().uuidString.lowercased()
    let real = try #require(Paths.real(cwd.path))
    let folder = root.appendingPathComponent("--" + real.dropFirst().replacing("/", with: "-") + "--")
    try Paths.ensure(folder)
    func write(_ id: String) throws { try Data("{}".utf8).write(to: folder.appendingPathComponent("1_\(id).jsonl")) }
    func file(_ argv: [String]) -> String? {
        let session = Session(cwd: cwd.path, command: "pi", agent: "pi", argv: ["pi"] + argv)
        let first = Conversations.Pick.first(since: Date(timeIntervalSinceNow: -60))
        return Conversations.piFile(of: session, runs: true, first, root: root)?.lastPathComponent
    }
    try write(other)
    #expect(file(["--session-id", mine]) == nil && file(["--session", mine]) == nil)
    #expect(file([]) == "1_\(other).jsonl")   // nothing says which is its own
    try write(mine)
    #expect(file(["--session-id", mine]) == "1_\(mine).jsonl")
}
