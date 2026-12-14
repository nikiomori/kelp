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
@Test func aPasswordPromptIsOnTheRecordUntilTheLineIsSent() async throws {
    let gate = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: gate) }
    let line = #"sleep 0.3; printf .; read x; echo "GOT[$x]"; sleep 30"#
    let wait = "while [ ! -e '\(gate)' ]; do sleep 0.05; done"
    let echoesAgain = "sleep 0.3; printf .; \(wait); stty echo; echo 'GOT[]'; sleep 30"
    let rows: [(script: String, typed: Bool, asks: Bool)] = [
        ("stty -echo; printf 'Password: '; \(line)", true, true),
        ("stty -echo; printf 'Enter passphrase for key: '; \(line)", true, true),
        ("stty -echo; printf 'Password: '; \(echoesAgain)", false, true),
        ("printf 'Password: '; \(line)", true, false),
        ("stty -echo; printf 'Name: '; \(line)", true, false)
    ]
    let w = try await world(
        agents: rows.indices.map {
            AgentManifest(id: "prompt\($0)", name: "Prompt", command: "/bin/sh", args: ["-c", rows[$0].script, "x"])
        })
    defer { w.d.stop() }
    for (i, row) in rows.enumerated() {
        let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "prompt\(i)"))
        func asking() async throws -> Bool? {
            try await w.c.call(SessionList()).first { $0.id == s.id }?.passwordPrompt
        }
        func screen() async throws -> String { try await w.c.call(SessionRead(id: s.id)) }
        // The prompt is up, and the output after it was read too: its chunk was looked at before the dot's.
        #expect(try await waitFor(10) { try await screen().contains(": .") }, "\(row.script)")
        if row.asks {
            #expect(try await waitFor(10) { try await asking() == true }, "\(row.script)")
        } else {
            await saved(w, s.id)
            #expect(try await asking() == nil, "\(row.script)")
        }
        if row.typed {
            w.c.notify(SessionWrite(id: s.id, base64: Data("hunter2\r".utf8).base64EncodedString()))
        } else {
            FileManager.default.createFile(atPath: gate, contents: nil)
        }
        #expect(try await waitFor(10) { try await screen().contains("GOT[") }, "\(row.script)")
        await saved(w, s.id)
        #expect(try await asking() == nil, "\(row.script)")
    }
}
