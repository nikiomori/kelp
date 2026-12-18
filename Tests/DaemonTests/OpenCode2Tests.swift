import Foundation
import Testing

@testable import Daemon

@Test func openCode2VersionAndArgv() {
    #expect(OpenCode2.major("opencode v2.2.7\n") == 2 && OpenCode2.major("1.17.11") == 1 && OpenCode2.major("") == 0)
    let picked = OpenCode2.argv(["opencode", "-m", "zai/glm", "--continue"])
    #expect(picked.argv == ["opencode", "--standalone", "--continue"] && picked.config == #"{"model":"zai\/glm"}"#)
    let again = OpenCode2.argv(["opencode", "--standalone"])
    #expect(again.argv == ["opencode", "--standalone"] && again.config == nil)
}

/// The version a binary prints decides, and is kept for that binary. One that doesn't answer (its first run, scanned by
/// macOS) is OpenCode 2, which updates itself, and is asked again next time.
@Test func openCode2IsToldByItsVersionAndANonAnswerIsntKept() throws {
    let dir = tmp().appendingPathComponent(UUID().uuidString), fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let exe = dir.appendingPathComponent("opencode"), version = dir.appendingPathComponent("version")
    try "#!/bin/sh\nexec cat \"$(dirname \"$0\")/version\"\n".write(to: exe, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let check = OpenCode2()
    for (printed, isTwo) in [(nil, true), ("1.17.11\n", false), ("opencode v2.6.3\n", false)] {
        if let printed { try printed.write(to: version, atomically: true, encoding: .utf8) }
        #expect(check.runs([exe.path]) == isTwo, "\(printed ?? "no answer")")   // the last: version 1 was kept
    }
    #expect(OpenCode2().runs([exe.path]) == true)
}

/// Kelp's plugin after the person's own, from cli.json, else the tui.jsonc OpenCode 2 hasn't migrated yet.
@Test func openCode2KeepsThePersonsPlugins() throws {
    let dir = tmp().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let kelp = URL(fileURLWithPath: "/k/hooks-opencode/tui")
    func plugins() throws -> [Any] {
        let text = OpenCode2.cliConfig(plugin: kelp, config: dir)
        return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])["plugins"]
            as? [Any] ?? []
    }
    #expect(try plugins() as? [String] == ["/k/hooks-opencode/tui"])
    try "{ // theirs\n\"plugin\": [\"./a.js\", [\"pkg\", {\"x\": 1}]] }".write(
        to: dir.appendingPathComponent("tui.jsonc"), atomically: true, encoding: .utf8)
    let legacy = try plugins()
    #expect(legacy.first as? String == "./a.js" && (legacy[1] as? [String: Any])?["package"] as? String == "pkg")
    try #"{"plugins": ["./b.js"]}"#.write(to: dir.appendingPathComponent("cli.json"), atomically: true, encoding: .utf8)
    #expect(try plugins() as? [String] == ["./b.js", "/k/hooks-opencode/tui"])
}

/// Kilo with Kelp's KILO_CONFIG_DIR reads the global AGENTS.md only there: the person's is linked in, and goes with it.
@Test func kiloGetsThePersonsAgentsFile() throws {
    let root = tmp().appendingPathComponent(UUID().uuidString)
    let dir = root.appendingPathComponent("hooks-kilo"), config = root.appendingPathComponent("config")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
        at: config.appendingPathComponent("kilo"), withIntermediateDirectories: true)
    let link = dir.appendingPathComponent("AGENTS.md")
    try SessionSetup.linkKiloInstructions(into: dir, config: config)
    #expect(!FileManager.default.fileExists(atPath: link.path))
    try "be brief".write(to: config.appendingPathComponent("kilo/AGENTS.md"), atomically: true, encoding: .utf8)
    try SessionSetup.linkKiloInstructions(into: dir, config: config)
    try SessionSetup.linkKiloInstructions(into: dir, config: config)   // again: the link is made anew
    #expect(try String(contentsOf: link, encoding: .utf8) == "be brief")
    try FileManager.default.removeItem(at: config.appendingPathComponent("kilo/AGENTS.md"))
    try SessionSetup.linkKiloInstructions(into: dir, config: config)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
}
