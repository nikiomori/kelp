import Core
import Foundation
import Testing

@testable import Daemon

/// A program's last done or failed report (OSC 7501) stays on its record once it exits, and so do the words of a failure
/// it reported; one that said neither keeps no report, and its failure says its exit code.
@Test(arguments: [
    ("state=error:msg=dGVzdHMgZmFpbGVk", 1, AgentStatus?.some(.error), String?.some("tests failed")),
    ("state=done", 0, .done, nil),
    ("state=working", 3, nil, "Ended with an error (exit code 3)")
])
func aProgramsLastReportOutlivesItsExit(report: String, code: Int, kept: AgentStatus?, summary: String?) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let command = "printf '\\033]7501;\(report)\\007'; sleep 0.3; exit \(code)"
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, command: command))
    func ended() async throws -> Session? {
        try await w.c.call(SessionList()).first { $0.id == s.id && $0.status == .exited }
    }
    #expect(try await waitFor { try await ended() != nil })
    let record = try await ended()
    #expect(record?.lastReport == kept && record?.exitCode == code)
    if let summary { #expect(record?.summary == summary) }
}
