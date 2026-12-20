import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

/// A terminal whose program waits for a password says so on its record, so the app types there in Secure Keyboard
/// Entry: a prompt, in any words, while the terminal reads without echo, a line or (as sudo) a key at a time. Sending
/// the line takes it down at once, and it stays down while echo is still off; so does echo coming back without a line
/// (⌃C). A prompt that echoes, or a silent read in a line editor's mode, never puts it up.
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
        ("stty -echo; printf 'Пароль: '; \(line)", true, true),
        ("stty -echo; printf 'Enter PIN: '; \(line)", true, true),
        ("stty -echo -icanon -iexten; printf 'Password: '; \(line)", true, true),   // sudo with pwfeedback
        ("printf 'Password: '; \(line)", true, false),
        ("stty -echo -icanon; printf 'Name: '; \(line)", true, false)   // zsh's line editor keeps IEXTEN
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

/// The terminal's mode alone says a password is read: echo off, and either whole lines or sudo's key-at-a-time mode.
/// Line editors, REPLs and full-screen programs read without echo too, and each changes one more flag.
@Test func aPasswordReadIsKnownByTheTerminalsMode() {
    let rows: [(name: String, lflag: Int32, iflag: Int32, oflag: Int32, reads: Bool)] = [
        ("shell running a command", ECHO | ICANON | ISIG | IEXTEN, ICRNL, OPOST, false),
        ("read -s, ssh, getpass", ICANON | ISIG | IEXTEN, ICRNL, OPOST, true),
        ("sudo, a key at a time", ISIG, ICRNL, OPOST, true),
        ("zsh", ISIG | IEXTEN, ICRNL, OPOST, false),
        ("readline, fish", ISIG, 0, OPOST, false),
        ("libedit", ISIG, ICRNL | INLCR, OPOST, false),
        ("Python 3.13 REPL", ISIG, ICRNL, 0, false),
        ("node, vim, tmux", 0, ICRNL, OPOST, false),
        ("raw mode", 0, 0, 0, false)
    ]
    for row in rows {
        var mode = termios()
        (mode.c_lflag, mode.c_iflag, mode.c_oflag) = (tcflag_t(row.lflag), tcflag_t(row.iflag), tcflag_t(row.oflag))
        #expect(PTY.readsPassword(mode) == row.reads, "\(row.name)")
    }
}
