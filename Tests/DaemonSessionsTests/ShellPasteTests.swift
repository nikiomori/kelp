import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A URL pasted at a Kelp terminal's zsh prompt goes in quoted, so its `?` and `&` aren't read as shell (zsh's own
/// bracketed-paste-url-magic). A paste widget the user's own files set up stays, and the URL goes in as pasted.
@Test(
    .timeLimit(minutes: 1),
    arguments: [
        ("", "echo 'https://a.example/?q=1&b=2'"),
        ("my-paste() { zle .bracketed-paste }\nzle -N bracketed-paste my-paste\n", "echo https://a.example/?q=1&b=2")
    ])
func aURLPastedAtTheZshPromptGoesInQuoted(zshrc: String, line: String) async throws {
    let home = tmp()
    try ("PS1='$ '\n" + zshrc).write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    var env = ["HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin", "SHELL": "/bin/zsh"]
    let manifest = AgentManifest(id: Session.shellAgent, name: "Shell", command: "/bin/zsh", args: ["-l"])
    let argv = ShellIntegration.start(["/bin/zsh", "-l"], manifest, env: &env, root: tmp())
    let ls = try LiveSession(
        record: Session(cwd: home.path, command: "/bin/zsh", agent: Session.shellAgent), manifest: manifest,
        argv: argv, env: env, historyDir: tmp(), cols: 100, rows: 30, callbacks: .init())
    ls.start()
    defer { _ = ls.discard() }
    ls.write(Data("true\r".utf8))   // the first prompt has come and gone: Kelp's hooks have run
    #expect(try await waitFor(20) { ls.snapshot.shellCommand?.ended != nil })
    ls.write(Data("echo \u{1B}[200~https://a.example/?q=1&b=2\u{1B}[201~\r".utf8))
    #expect(try await waitFor(20) { ls.snapshot.shellCommand?.line.hasPrefix("echo") == true })
    #expect(ls.snapshot.shellCommand?.line == line)
}
