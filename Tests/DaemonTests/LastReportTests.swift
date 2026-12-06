import Agents
import Core
import Foundation
import Testing

@testable import Daemon

/// How a session said its state last: an OSC 7501 report its program printed, `kelp report`, or a hook.
enum Said: Sendable {
    case printed(String), report(String), hook(String)
}

/// A program's last done or failed report (OSC 7501, `kelp report`) stays on its record once it exits, and so do the
/// words of a failure it reported; one that said neither keeps no report, and its failure says its exit code. What a
/// hook said clears at exit, as an agent's did before, and so does what an agent with hooks reports (herdr's hooks).
@Test(arguments: [
    (Said.printed("state=done"), false, 0, AgentStatus?.some(.done), String?.none),
    (.printed("state=error:msg=dGVzdHMgZmFpbGVk"), false, 1, .error, "tests failed"),
    (.printed("state=working"), false, 3, nil, "Ended with an error (exit code 3)"),
    (.report("done"), false, 0, .done, nil),
    (.hook("done"), true, 0, nil, nil),   // an agent's hook
    (.report("done"), true, 0, nil, nil),   // a hooked agent's reports are its hooks (herdr's)
    (.hook("error"), false, 1, nil, "Ended with an error (exit code 1)")
])
func aProgramsLastReportOutlivesItsExit(said: Said, agent: Bool, code: Int, kept: AgentStatus?, summary: String?)
    async throws
{
    let gate = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: gate) }
    let printed = if case .printed(let report) = said { "printf '\\033]7501;\(report)\\007'; " } else { "" }
    let script = "\(printed)while [ ! -e '\(gate)' ]; do sleep 0.05; done; exit \(code)"
    let hooked = AgentManifest(
        id: "hooked", name: "Hooked", command: "/bin/sh", args: ["-c", script, "x"], hooks: .settingsFlag("--settings"))
    let w = try await world(agents: [hooked])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w).id
    let s = try await w.c.call(
        agent ? SessionCreate(worktreeId: wt, agent: hooked.id) : SessionCreate(worktreeId: wt, command: script))
    switch said {
    case .printed: break
    case .report(let state): _ = try await w.c.call(SessionReport(id: s.id, state: state))
    case .hook(let event): _ = try await w.c.call(SessionHook(id: s.id, event: event))
    }
    FileManager.default.createFile(atPath: gate, contents: nil)
    func ended() async throws -> Session? {
        try await w.c.call(SessionList()).first { $0.id == s.id && $0.status == .exited }
    }
    #expect(try await waitFor { try await ended() != nil })
    let record = try await ended()
    #expect(record?.lastReport == kept && record?.exitCode == code)
    if let summary { #expect(record?.summary == summary) }
}
