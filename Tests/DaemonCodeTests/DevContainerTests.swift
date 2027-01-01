import Agents
import Core
import CoreMachines
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// Writes a stand-in program `name` into `bin`.
private func fake(_ bin: URL, _ name: String, _ body: String) throws {
    let file = bin.appendingPathComponent(name)
    try ("#!/bin/sh\n" + body).write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
}

/// Runs `argv` with only `bin` and the system's folders on the PATH; returns its exit status and what it printed.
private func run(_ argv: [String], in folder: String, bin: URL, env: [String: String] = [:]) throws -> (Int32, String) {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: argv[0])
    p.arguments = Array(argv.dropFirst())
    p.currentDirectoryURL = URL(fileURLWithPath: folder)
    p.environment = ["PATH": bin.path + ":/usr/bin:/bin"].merging(env) { $1 }
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
}

/// The wrapper brings the container up (once), then runs the command there through `docker exec`: in the folder, as the
/// container's user, the environment by name only, the folders mounted at their own paths.
@Test func aCommandRunsInItsProjectsDevContainer() throws {
    let bin = tmp(), log = tmp().appendingPathComponent("calls").path
    try fake(
        bin, "devcontainer",
        #"echo "devcontainer $*" >> "$LOG"; echo '{"outcome":"success","containerId":"c1","remoteUser":"vscode"}'"#)
    // docker ps: nothing runs yet; docker exec: the command after the container's id, run here.
    try fake(
        bin, "docker",
        #"""
        echo "docker $*" >> "$LOG"
        [ "$1" = exec ] || exit 0
        while [ "$1" != c1 ]; do shift; done; shift; exec "$@"
        """#)
    let folder = tmp().path
    let argv = DevContainer.wrap(
        ["sh", "-c", "echo ran in $(pwd)"], cwd: folder, in: (folder, "/p/main"),
        readOnly: ["/k/skills"], env: ["SECRET_X"])
    let (_, printed) = try run(
        argv, in: folder, bin: bin, env: ["LOG": log, "SECRET_X": "s3cr3t", "TERM": "xterm-256color"])
    let calls = try String(contentsOfFile: log, encoding: .utf8)
    #expect(printed.contains("Starting the dev container") && printed.contains("ran in"), "\(printed)")
    #expect(
        calls.contains(
            "devcontainer up --workspace-folder \(folder) --mount type=bind,source=\(folder),target=\(folder)"))
    #expect(calls.contains("--mount type=bind,source=/p/main,target=/p/main"))
    #expect(calls.contains("--mount type=bind,source=/k/skills,target=/k/skills,readonly"))
    #expect(calls.contains("docker exec -i -u vscode -w \(folder) -e SECRET_X -e TERM c1 sh -c"))
    #expect(!calls.contains("s3cr3t"), "a secret goes by name, never on a command line")
}

/// When the container can't be had, the terminal says why and nothing runs: the Dev Containers CLI or docker missing,
/// or `devcontainer up` giving no container.
@Test func aDevContainerThatCantStartSaysWhy() throws {
    let up = #"echo '{"outcome":"error","message":"no Dockerfile"}'"#
    // docker exec makes the command's last word, a file, as if the command ran
    let docker = #"if [ "$1" = exec ]; then for a; do :; done; touch "$a"; fi"#
    let rows: [(programs: [String: String], status: Int32, says: [String])] = [
        (["docker": docker], 127, ["the Dev Containers CLI isn't installed"]),
        (["devcontainer": up], 127, ["docker isn't here"]),
        (["devcontainer": up, "docker": docker], 1, ["no Dockerfile", "the dev container didn't start"])
    ]
    for row in rows {
        let bin = tmp(), folder = tmp().path
        for (name, body) in row.programs { try fake(bin, name, body) }
        let argv = DevContainer.wrap(
            ["touch", folder + "/ran"], cwd: folder, in: (folder, folder), readOnly: [], env: [])
        let (status, printed) = try run(argv, in: folder, bin: bin)
        #expect(status == row.status, "\(row.programs.keys.sorted()): \(printed)")
        for words in row.says { #expect(printed.contains(words), "\(printed)") }
        #expect(!FileManager.default.fileExists(atPath: folder + "/ran"))
    }
}

/// Inside, a terminal is the container's shell and Claude-style hooks report through the terminal, not tmux; the
/// folders an agent's command line names of Kelp's are mounted.
@Test func whatRunsInsideFitsTheContainer() throws {
    let shell = try DevContainer.inside(
        ["/bin/zsh", "-l"], AgentManifest(id: "shell", name: "Shell", command: "/bin/zsh"))
    #expect(shell.first == "sh" && shell.last?.contains("bash -l") == true)
    var claude = AgentManifest(id: "claude", name: "Claude Code", command: "claude")
    claude.hooks = .settingsFlag("--settings")
    let run = try DevContainer.inside(["claude", "--settings", "/k/hooks.json", "--plugin-dir", "/k/skills"], claude)
    let hooks = try #require(run.firstIndex(of: "--settings").map { run[$0 + 1] })
    #expect(hooks.contains("7501") && !hooks.contains("tmux") && !hooks.contains("/k/hooks.json"))
    #expect(DevContainer.named(in: run) == ["/k/skills"])
}

/// A project runs in its container only when the user says so and the folder has one.
@Test func onlyAProjectTurnedOnWithAConfigRunsInItsContainer() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let repo = try await c.call(RepoAdd(path: try makeRepo()))
    let setup = d.sessions.setup
    #expect(setup.devContainer(repo.path) == nil)
    try d.store.setDaemonState(Repo.devContainerKey, [repo.id])
    #expect(setup.devContainer(repo.path) == nil, "no devcontainer.json")
    try FileManager.default.createDirectory(atPath: repo.path + "/.devcontainer", withIntermediateDirectories: true)
    try "{}".write(toFile: repo.path + "/.devcontainer/devcontainer.json", atomically: true, encoding: .utf8)
    #expect(setup.devContainer(repo.path + "/sub")?.folder == repo.path)
    var env: [String: String] = [:]
    let run = try setup.launchArgv(
        ["/bin/zsh", "-l"], cwd: repo.path, manifest: AgentManifest(id: "shell", name: "Shell", command: "/bin/zsh"),
        env: &env)
    #expect(run.first == "/bin/sh" && run[2].contains("--workspace-folder"))
}

/// A project's terminals run in the machine its menu names (Run Terminals In), while that machine is there: its shell
/// and Run commands through `kelp vm run` in the same folder; its agents, a tmux session and a machine's own terminal
/// stay here.
@Test func aProjectsTerminalsRunInItsMachine() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let repo = try await c.call(RepoAdd(path: try makeRepo()))
    let setup = d.sessions.setup
    try d.store.setDaemonState(Repo.machineKey, [repo.id: "deb"])
    #expect(setup.machine(repo.path) == nil, "no machine called deb")
    let folder = d.root.appendingPathComponent("vms/deb")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONEncoder().encode(
        VMMachine(name: "deb", image: "debian-13", cpus: 2, memoryMiB: 2048, diskGiB: 32, user: "niko")
    ).write(to: folder.appendingPathComponent("machine.json"))
    #expect(setup.machine(repo.path + "/sub") == "deb")
    func inside(_ argv: [String], _ id: String) -> [String]? {
        SessionSetup.inMachine(
            argv, AgentManifest(id: id, name: id, command: argv[0]), machine: "deb", cwd: "/p", kelp: "/k/kelp")
    }
    #expect(inside(["/bin/zsh", "-l"], "shell") == ["/k/kelp", "vm", "run", "deb", "--cwd", "/p"])
    #expect(inside(["/bin/zsh", "-lc", "npm test"], "custom")?.suffix(2) == ["--", "npm test"])
    #expect(inside(["/bin/zsh", "-lc", "kelp vm run deb --home"], "custom") == nil)
    #expect(inside(["claude"], "claude") == nil)
}
