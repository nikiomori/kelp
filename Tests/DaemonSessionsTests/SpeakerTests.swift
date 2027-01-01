import AgentData
import Agents
import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// Who speaks for an agent in a spoken call (`Speaker`): one program for the whole call, told one thing after another.

/// Claude Code's stand-in: it notes what it is told, answers each line with its words in two pieces, and "slow" only
/// once it is cut short. "die" ends it.
private func speaker(_ dir: URL, patience: TimeInterval = 10) throws -> Speaker {
    let file = dir.appendingPathComponent("claude")
    try #"""
    #!/bin/sh
    cd '\#(dir.path)'
    echo start >> starts
    say() { echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"'"$1"'"}}}'; }
    while read -r line; do
      printf '%s\n' "$line" >> told
      case "$line" in
        *interrupt*) echo '{"type":"result","is_error":true,"subtype":"error_during_execution"}' ;;
        *slow*) say "SAY slow" ;;
        *die*) echo gone >&2; exit 1 ;;
        *) say "ANSWER "; say "yes."; echo '{"type":"result","is_error":false}' ;;
      esac
    done
    """#.write(to: file, atomically: true, encoding: .utf8)
    chmod(file.path, 0o755)
    return Speaker(name: "Claude Code", command: file.path, env: ["PATH": "/usr/bin:/bin"], patience: patience)
}
private func asks(_ words: String, before: String = "") -> SessionSpeak {
    SessionSpeak(id: "s", ask: words, happened: words, before: before)
}
private func lines(_ dir: URL, _ name: String) throws -> [String] {
    try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8).split(separator: "\n").map(String.init)
}

/// The call so far is told only to a program that wasn't there for it.
@Test func aSpeakerIsKeptThroughTheCall() async throws {
    let dir = tmp(), speaker = try speaker(dir), heard = OSAllocatedUnfairLock(initialState: [String]())
    defer { speaker.end() }
    let first = try await speaker.answer(asks("one", before: "earlier")) { said in heard.withLock { $0.append(said) } }
    let second = try await speaker.answer(asks("two", before: "earlier")) { _ in }
    #expect(first == "ANSWER yes." && second == first && heard.withLock { $0 } == ["ANSWER ", "ANSWER yes."])
    let told = try lines(dir, "told")
    #expect(try lines(dir, "starts").count == 1 && told.count == 2)
    #expect(told[0].contains("earlier") && !told[1].contains("earlier"))
}

/// Who goes on talking is answered once, about all they said.
@Test func aNewerQuestionCutsTheAnswerShort() async throws {
    let dir = tmp(), speaker = try speaker(dir), began = AsyncStream<Void>.makeStream()
    defer { speaker.end() }
    let slow = Task { try await speaker.answer(asks("slow")) { _ in began.continuation.yield() } }
    for await _ in began.stream { break }
    #expect(try await speaker.answer(asks("more")) { _ in } == "ANSWER yes.")
    await #expect(throws: CancellationError.self) { try await slow.value }
    #expect(try lines(dir, "told").count == 3)
}

/// A call goes on without its speaker, so it has to hear soon that there is none.
@Test(arguments: ["slow", "die"]) func aSpeakerThatFailsIsOver(how: String) async throws {
    let speaker = try speaker(tmp(), patience: how == "slow" ? 0.5 : 10)
    await #expect(throws: RPCError.self) { try await speaker.answer(asks(how)) { _ in } }
    #expect(speaker.isOver)
}

/// An agent that isn't Claude Code has nobody to speak for it, and a call that is over, or never was, can be hung up.
@Test func onlyClaudeCodeIsSpokenFor() async throws {
    let (d, c, _) = try daemon(agents: [AgentManifest(id: "other", name: "Other", command: "/bin/cat")])
    defer { d.stop() }
    let chat = try await c.call(SessionCreate(cwd: tmp().path, agent: "other", title: "Uploads"))
    await #expect(throws: RPCError.self) {
        try await c.call(SessionSpeak(id: chat.id, ask: "1", happened: "They said: hi", before: ""))
    }
    _ = try await c.call(SessionHangUp(id: chat.id))
    _ = try await c.call(SessionKill(id: chat.id))
}
