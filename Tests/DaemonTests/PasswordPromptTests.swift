import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

/// A terminal whose program waits for a password says so on its record, so the app types there in Secure Keyboard
/// Entry: echo off after a prompt that asks for a password or passphrase. Sending the line takes it down at once, even
/// while echo stays off; so does echo coming back without a line (⌃C). A prompt that echoes, or a silent read that
/// asks for no secret, never puts it up.
@Test(arguments: [
    (#"stty -echo; printf 'Password: '; sleep 1; printf .; read x; echo "GOT[$x]"; sleep 30"#, "hunter2\r", true),
    (
        #"stty -echo; printf 'Enter passphrase for key: '; sleep 1; printf .; read x; echo "GOT[$x]"; sleep 30"#,
        "hunter2\r", true
    ),
    (#"stty -echo; printf 'Password: '; sleep 1; printf .; sleep 2; stty echo; echo "GOT[]"; sleep 30"#, "", true),
    (#"printf 'Password: '; sleep 1; printf .; read x; echo "GOT[$x]"; sleep 30"#, "hunter2\r", false),
    (#"stty -echo; printf 'Name: '; sleep 1; printf .; read x; echo "GOT[$x]"; sleep 30"#, "hunter2\r", false)
])
func aPasswordPromptIsOnTheRecordUntilTheLineIsSent(script: String, keys: String, asks: Bool) async throws {
    let prompt = AgentManifest(id: "prompt", name: "Prompt", command: "/bin/sh", args: ["-c", script, "x"])
    let w = try await world(agents: [prompt])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "prompt"]), as: Session.self)
    func record() async throws -> Session? {
        try await w.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    func screen() async throws -> String {
        (try await w.c.call("session.read", .obj(["id": .string(s.id)]))).string ?? ""
    }
    // The prompt is up, and the output after it was read too: its chunk was looked at before the dot's.
    #expect(try await waitFor(10) { try await screen().contains(": .") })
    if asks {
        #expect(try await waitFor(10) { try await record()?.passwordPrompt == true })
    } else {
        await saved(w, s.id)
        #expect(try await record()?.passwordPrompt == nil)
    }
    if !keys.isEmpty {
        w.c.notify(
            "session.write", .obj(["id": .string(s.id), "base64": .string(Data(keys.utf8).base64EncodedString())]))
    }
    #expect(try await waitFor(10) { try await screen().contains("GOT[") })
    await saved(w, s.id)
    #expect(try await record()?.passwordPrompt == nil)
}
