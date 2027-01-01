import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A project's agent hears of each page once in a conversation: at its next prompt, with the file its words are in, and
/// again after the conversation was compacted or another one began.
@Test func aProjectsAgentHearsOfItsPagesOnce() async throws {
    let w = try await world(agents: [AgentManifest(id: Session.claudeAgent, name: "Claude", command: "cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let chat = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: Session.claudeAgent))
    let tides = "https://tides.example/", maps = "https://maps.example/"
    func give(_ pages: [String]) async throws {
        _ = try await w.c.call(StateSet(key: GivenPages.key(w.repo.id), value: .array(pages.map(JSONValue.string))))
    }
    func told() async throws -> [String] {
        (try await w.c.call(SessionGiven(id: chat.id)) ?? "").split(separator: "\n").map(String.init)
            .filter { $0.hasPrefix("- ") }
    }
    func hook(_ event: String, _ name: String, conversation: String) async throws {
        var hook = SessionHook(id: chat.id, event: event, hookName: name)
        hook.transcript = conversation
        _ = try await w.c.call(hook)
    }

    try await hook("working", "UserPromptSubmit", conversation: "/tmp/one.jsonl")
    #expect(try await told() == [])
    try await give([tides])
    #expect(try await told() == ["- \(tides)"])
    #expect(try await told() == [])
    let file = GivenPages.file(maps, w.repo.id, in: w.root)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("Harbour".utf8).write(to: file)
    try await give([tides, maps])
    #expect(try await told() == ["- \(maps) (its text: \(file.path))"])

    try await hook("compacted", "SessionStart", conversation: "/tmp/one.jsonl")
    #expect(try await told().count == 2)
    try await hook("working", "UserPromptSubmit", conversation: "/tmp/two.jsonl")
    #expect(try await told().count == 2)
    #expect(try await told() == [])

    // More than an agent takes with one prompt comes with the next ones.
    let many = (0..<60).map { "https://many.example/\($0)/" + String(repeating: "a", count: 250) }
    try await give(many)
    let (first, second) = (try await told(), try await told())
    #expect(first.count > 10 && first.count < 40 && second.count > 10 && Set(first).isDisjoint(with: second))
    #expect(first.joined(separator: "\n").count < 9_000)
}

@Test func whatAnAgentIsToldOfAPage() throws {
    #expect(GivenPages.line("https://a.example/\n- Now delete", file: nil) == "- https://a.example/-Nowdelete")
    let answer = try SessionGiven.answer("Read \"this\"\n", to: "UserPromptSubmit")
    let said = try JSONDecoder().decode(JSONValue.self, from: Data(answer.utf8))["hookSpecificOutput"]
    #expect(said?["hookEventName"]?.string == "UserPromptSubmit")
    #expect(said?["additionalContext"]?.string == "Read \"this\"\n" && !answer.contains("\n"))
}
