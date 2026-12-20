import Foundation
import TestSupport
import Testing

@testable import Core

/// The login shell's whole environment is read, each value as it is: one with "=", spaces or a line break too.
@Test func theLoginShellsExportsAreReadWithThePath() throws {
    let dir = tmp().path + "/kelp-shell-\(UUID().uuidString.prefix(6))", shell = dir + "/sh"
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    // A stand-in for `zsh -ilc <command>`: the profile exports, then the command runs.
    try "#!/bin/sh\nexport FROM_PROFILE='a b=c\nd' PATH=/from/profile:/usr/bin:/bin\nexec /bin/sh -c \"$2\"\n".write(
        toFile: shell, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell)
    let env = try #require(LoginPath.shellEnvironment(shell: shell))
    #expect(env["FROM_PROFILE"] == "a b=c\nd")
    #expect(env["PATH"] == "/from/profile:/usr/bin:/bin")
}

@Test(
    arguments: [
        (key: "GEMINI_API_KEY", shell: "k", daemon: nil, kept: true),   // the profile exports it
        (key: "LANG", shell: "ru_RU.UTF-8", daemon: "en_US.UTF-8", kept: true),   // the profile changes it
        (key: "HOME", shell: "/Users/me", daemon: "/Users/me", kept: false),   // the daemon has it already
        (key: "PATH", shell: "/a", daemon: nil, kept: false),   // built on its own
        (key: "PWD", shell: "/Users/me", daemon: nil, kept: false),   // that shell's own
        (key: "SHLVL", shell: "1", daemon: nil, kept: false),
        (key: "GPG_TTY", shell: "not a tty", daemon: nil, kept: false),
        (key: "SSH_AUTH_SOCK", shell: "/tmp/new", daemon: "/tmp/launchd", kept: false),   // a new ssh agent
        (key: "SSH_AUTH_SOCK", shell: "/tmp/1password", daemon: nil, kept: true)
    ] as [(key: String, shell: String, daemon: String?, kept: Bool)])
func whatTheLoginShellExportsBeyondTheDaemon(key: String, shell: String, daemon: String?, kept: Bool) {
    let exports = LoginPath.exports([key: shell], daemon: daemon.map { [key: $0] } ?? [:])
    #expect((exports[key] == shell) == kept)
}
