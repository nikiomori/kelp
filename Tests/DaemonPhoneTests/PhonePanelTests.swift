import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// Installs an extension with this extension.json, allowed as it is now unless `allowed` is false, as Kelp's window
/// records it.
private func install(_ w: World, _ id: String, _ manifest: String, allowed: Bool = true) throws {
    let folder = w.root.appendingPathComponent("extensions/\(id)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(manifest.utf8).write(to: folder.appendingPathComponent("extension.json"))
    guard allowed else { return }
    let store = w.d.sessions.store, key = ExtensionFiles.extensionTrustKey
    var record: [String: JSONValue] = [:]
    if case .object(let was)? = try store.daemonState(key, as: JSONValue.self) { record = was }
    record[id] = .string(ExtensionFiles.extensionDigest(folder))
    try store.setDaemonState(key, JSONValue.object(record))
}

/// A list panel "box" whose command prints `rows`, with an action that writes the row's name to `out`.
private func boxes(_ rows: String, out: String = "/dev/null", more: String = "") -> String {
    let command = String(decoding: (try? JSONEncoder().encode("printf '%s' '\(rows)'")) ?? Data(), as: UTF8.self)
    return #"""
        {"id": "x.boxes", "name": "Boxes", "contributes": {
          "settings": [{"key": "boxes.unit", "title": "Unit", "type": "string", "default": "kg"}],
          "panels": [
            {"id": "web", "title": "Page", "web": "index.html"},
            {"id": "list", "title": "Boxes", "list": {
              "command": \#(command), "title": "${name}", "subtitle": "${size} ${setting:boxes.unit}",
              "status": {"field": "state", "map": {"up": "working"}}, "empty": "No boxes", "refresh": 5,
              "actions": [
                {"title": "Shell", "terminal": "sh"}, {"title": "Look", "open": "https://example.com"},
                {"title": "Note", "run": "printf %s ${name} > '\#(out)'"},
                {"title": "Drop", "run": "echo gone >&2; exit 3", "confirm": "Drop ${name}?", "if": "loose"}
              ]}}]}\#(more)}
        """#
}

/// An extension "x" with one list panel "p" of this command and these actions (JSON).
private func panel(_ command: String, actions: String = "[]") throws -> String {
    let line = String(decoding: try JSONEncoder().encode(command), as: UTF8.self)
    return #"""
        {"id": "x", "contributes": {"panels": [
          {"id": "p", "title": "P", "list": {"command": \#(line), "actions": \#(actions)}}]}}
        """#
}

/// The bridge's answer for the world's project, as a paired phone gets it.
private func ask(_ w: World, _ method: String, _ what: String, _ body: [String: JSONValue]) async -> PhoneBridge.Reply {
    await w.d.sessions.phone.answer(
        PhoneBridge.Ask(n: 1, method: method, path: "projects/\(w.repo.id)/\(what)", body: .object(body)), from: "phone"
    )
}
private func rows(_ reply: PhoneBridge.Reply) -> [JSONValue] { reply.body?["rows"]?.array ?? [] }

/// A phone lists the panels made of rows, of extensions that are on, allowed as they are and have their tools. A panel
/// that is a page can run any command, so it is never listed.
@Test func aPhoneListsOnlyTheListPanelsThatMayRun() async throws {
    let w = try await world(agents: [])
    defer { w.d.stop() }
    try install(w, "a", boxes("[]"))
    try install(w, "b", boxes("[]").replacing("x.boxes", with: "x.off"))
    try install(w, "c", boxes("[]"), allowed: false)
    try install(w, "d", boxes("[]", more: #", "requires": ["kelp-no-such-tool"]"#))
    try install(w, "e", #"{"id": "x.page", "contributes": {"panels": [{"id": "p", "title": "P", "web": "p.html"}]}}"#)
    _ = try await w.c.call(SettingsSet(key: SettingKeys.disabledExtensions.key, value: .array([.string("x.off")])))
    let list = PhoneBridge.Ask(n: 1, method: "GET", path: "agents", body: nil)
    let reply = await w.d.sessions.phone.answer(list, from: "phone")
    #expect(reply.body?["panels"] == .array([.object(["id": "a/list", "title": "Boxes"])]))
    for id in ["b/list", "c/list", "d/list", "a/web", "e/p", "../a/list"] {
        #expect(await ask(w, "GET", "panel", ["panel": .string(id)]).status == 404, "\(id)")
    }
    // Changed since it was allowed: gone until it is allowed again.
    try install(w, "a", boxes("[1]"), allowed: false)
    #expect(await ask(w, "GET", "panel", ["panel": "a/list"]).status == 404)
}

/// The rows a phone gets: title, subtitle with a setting's default, status, and only the actions that run a command.
@Test func aPhoneReadsAPanelsRows() async throws {
    let w = try await world(agents: [])
    defer { w.d.stop() }
    try install(w, "a", boxes(#"[{"name":"one","size":2,"state":"up","loose":true},{"name":"two","size":3}]"#))
    let reply = await ask(w, "GET", "panel", ["panel": "a/list"]), found = rows(reply)
    #expect(reply.status == 200 && reply.body?["error"] == nil && reply.body?["all"] == .int(2))
    #expect(found.map { $0["title"]?.string } == ["one", "two"])
    #expect(found.map { $0["subtitle"]?.string } == ["2 kg", "3 kg"])
    #expect(found.map { $0["status"]?.string } == ["working", nil])
    #expect(found.map { $0["actions"]?.array?.map { $0["title"]?.string } } == [["Note", "Drop"], ["Note"]])
    #expect(found.first?["actions"]?.array?.last?["asks"] == "Drop one?")
}

@Test func aPhoneHearsWhyAPanelsCommandFailed() async throws {
    let w = try await world(agents: [])
    defer { w.d.stop() }
    let panels: [(folder: String, command: String, error: String?)] = [
        ("x", "exit 4", "Exit code 4"), ("y", "echo no docker >&2; exit 1", "no docker"), ("z", "echo '[]'", nil)
    ]
    for (folder, command, error) in panels {
        try install(w, folder, try panel(command))
        let reply = await ask(w, "GET", "panel", ["panel": .string(folder + "/p")])
        #expect(
            reply.status == 200 && reply.body?["error"]?.string == error && rows(reply).isEmpty, "\(command)")
    }
}

/// More rows than a relay passes: as many as fit, with how many there are.
@Test func aPhoneGetsTheRowsThatFit() async throws {
    let w = try await world(agents: [])
    defer { w.d.stop() }
    let command = #"for i in {1..40}; do printf '{"name":"%s"}\n' $i$(printf x%.0s {1..20000}); done"#
    try install(w, "x", try panel(command))
    let reply = await ask(w, "GET", "panel", ["panel": "x/p"])
    #expect(reply.body?["all"] == .int(40) && (1..<40).contains(rows(reply).count))
    #expect(
        try JSONEncoder().encode(reply).count < 3 << 19, "sealed and in base64 it stays under a relay's two megabytes")
}

/// An action runs the command the phone showed, with the row's values as data. Another command, an action the row
/// doesn't offer and one that doesn't run a command are refused.
@Test func aPhoneRunsAPanelsActionAsShown() async throws {
    let w = try await world(agents: []), out = w.root.appendingPathComponent("out")
    defer { w.d.stop() }
    let evil = "$(touch \(w.root.path)/pwned)"
    try install(w, "a", boxes(#"[{"name":"\#(evil)","loose":1},{"name":"two"}]"#, out: out.path))
    let found = rows(await ask(w, "GET", "panel", ["panel": "a/list"]))
    func run(_ row: Int, _ at: Int, runs: JSONValue?) async -> PhoneBridge.Reply {
        await ask(
            w, "POST", "panelrun",
            ["panel": "a/list", "at": .int(at), "item": found[row]["item"] ?? .null, "runs": runs ?? .null])
    }
    try #require(found.count == 2)
    let shown = found[0]["actions"]?.array?.map { $0["runs"] } ?? []
    try #require(shown.count == 2)
    let ran = await run(0, 2, runs: shown[0])
    #expect(ran.status == 200 && ran.body?["error"] == .null)
    #expect(try String(contentsOf: out, encoding: .utf8) == evil)
    #expect(!FileManager.default.fileExists(atPath: w.root.path + "/pwned"))
    #expect(await run(0, 3, runs: shown[1]).body?["error"] == "gone", "why it failed")
    for (row, at, runs) in [(0, 2, "rm -rf /"), (1, 3, "echo gone >&2; exit 3"), (0, 0, "sh"), (0, 9, "")] {
        #expect(await run(row, at, runs: .string(runs)).status == 409, "\(row) \(at)")
    }
}

/// A command slower than a relay waits goes on, and the phone is told so.
@Test func aPhoneIsToldAnActionStillRuns() async throws {
    let w = try await world(agents: []), out = w.root.appendingPathComponent("out")
    defer { w.d.stop() }
    let run = "sleep 1; echo done > '\(out.path)'"
    try install(w, "x", try panel("true", actions: #"[{"title": "Go", "run": "\#(run)"}]"#))
    let sent = JSONValue.object(["panel": "x/p", "at": 0, "item": .object([:]), "runs": .string(run)])
    let reply = await w.d.sessions.phone.runPanelAction(in: w.repo, sent, wait: 0.05)
    #expect(reply.body == .object(["running": .bool(true)]))
    #expect(try await waitFor(10) { FileManager.default.fileExists(atPath: out.path) })
}
