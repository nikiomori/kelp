import Core
import Foundation
import IOKit.pwr_mgt
import Testing

@testable import Daemon

final class EventBox: @unchecked Sendable {
    private let l = NSLock()
    private var events: [(String, JSONValue)] = []
    func add(_ m: String, _ p: JSONValue) { l.withLock { events.append((m, p)) } }
    func last(_ m: String) -> JSONValue? { l.withLock { events.last { $0.0 == m }?.1 } }
}

@Test func settingsLoadSetAndHandEdit() async throws {
    let root = tmp()
    try
        #"{"sessions.hibernateMinutes":5,"power.keepAwake":"off","accounts.profiles":[{"name":"Work","agent":"claude","dir":"/x"}]}"#
        .write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    let d = try Daemon(root: root)
    try d.start()
    defer { d.stop() }
    let c = try client(root)
    let box = EventBox()
    c.onNotification = { box.add($0, $1) }

    let s0 = try await c.call("settings.get")
    #expect(
        s0["sessions.hibernateMinutes"] == 5 && s0["power.keepAwake"] == "off"
            && s0["accounts.profiles"]?.array?.count == 1)

    let s1 = try await c.call("settings.set", .obj(["key": "editor.fontSize", "value": 13]))
    #expect(s1["editor.fontSize"] == 13)
    let file = root.appendingPathComponent("settings.json")
    let text = try String(contentsOf: file, encoding: .utf8)
    #expect(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) == s1)
    let (a, e) = (try #require(text.range(of: "accounts.profiles")), try #require(text.range(of: "editor.fontSize")))
    #expect(text.contains("\n  ") && a.lowerBound < e.lowerBound)   // pretty-printed, sorted keys
    #expect(try await waitFor { box.last("event.settings")?["settings"] == s1 })
    #expect(try await c.call("settings.set", .obj(["key": "editor.fontSize"]))["editor.fontSize"] == nil)   // no value removes

    try #"{"theme": "dark"}"#.write(to: file, atomically: true, encoding: .utf8)   // a hand edit
    #expect(try await waitFor { box.last("event.settings")?["settings"] == .obj(["theme": "dark"]) })
    #expect(try await c.call("settings.get") == .obj(["theme": "dark"]))
    try "{ not json".write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
    #expect(!d.settings.reloadIfChanged())   // read now, as the file watch reads it: it doesn't parse
    #expect(try await c.call("settings.get") == .obj(["theme": "dark"]))   // a broken file keeps the last good settings
    try #"{"theme": "light"}"#.write(to: file, atomically: true, encoding: .utf8)   // and the next good edit is heard
    #expect(try await waitFor { box.last("event.settings")?["settings"] == .obj(["theme": "light"]) })
}

/// Each save of settings.json that doesn't read is told with its line, so the app says so each time; and once when it
/// reads again. `settings.problem` says the same to a window that comes later.
@Test func aBrokenSaveIsToldWithItsLine() async throws {
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let box = EventBox()
    c.onNotification = { box.add($0, $1) }
    _ = try await c.call("settings.get")   // heard from now on
    let file = root.appendingPathComponent("settings.json")
    func save(_ text: String, after seconds: TimeInterval) throws {
        try text.write(to: file, atomically: true, encoding: .utf8)
        let later = Date().addingTimeInterval(seconds)   // a date the last read can't have seen
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
    }
    try save("{\n  \"theme\": \"dark\"\n  \"x\": 1\n}\n", after: 5)
    let broken: JSONValue = .obj(["broken": true, "line": 3])
    #expect(try await waitFor { box.last("event.settingsProblem") == broken })
    #expect(try await c.call("settings.problem") == broken)
    await #expect(
        throws: RPCError.invalidParams(
            "settings.json has an error on line 3, so the change wasn't saved. Fix the file (or remove it) and try again."
        )
    ) {
        try await c.call("settings.set", .obj(["key": "theme", "value": "light"]))
    }
    try save("{\n  \"theme\": \"dark\",\n  \"x\": 1\n}\n", after: 10)
    #expect(try await waitFor { box.last("event.settingsProblem") == .obj(["broken": false]) })
    #expect(try await c.call("settings.problem") == .obj(["broken": false]))
}

/// What the window declared holds for a set from anyone else (`kelp settings set`), and never for the window's own.
@Test func onlyASetFromOutsideTheWindowIsChecked() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    _ = try await c.call("settings.declare", .obj(["kinds": .obj(["terminal.fontSize": "number"])]))
    #expect(
        try await c.call("settings.set", .obj(["key": "terminal.fontsize", "value": 14]))["terminal.fontsize"] == 14)
    d.clients.standIn(window: "/nowhere/KelpApp")   // this test runner is a terminal's kelp now
    await #expect(
        throws: RPCError.invalidParams(
            "“terminal.fontsizee” isn't a setting Kelp knows. Did you mean terminal.fontSize?")
    ) {
        try await c.call("settings.set", .obj(["key": "terminal.fontsizee", "value": 14]))
    }
    #expect(
        try await c.call("settings.set", .obj(["key": "terminal.fontSize", "value": 15]))["terminal.fontSize"] == 15)
    await #expect(throws: RPCError.self) {
        try await c.call("settings.declare", .obj(["kinds": .obj([:])]))   // only the window declares
    }
}

@Test func uiRelayReachesTheApp() async throws {
    let (d, agent, root) = try daemon()
    defer { d.stop() }
    #expect(try await agent.call("ui.state") == .object([:]))
    await #expect(throws: RPCError.internalError("The Kelp app isn't running")) {
        try await agent.call("ui.open", .obj(["uri": "/a.swift"]))
    }

    let app = try client(root)
    let box = EventBox()
    app.onNotification = { box.add($0, $1) }
    let state: JSONValue = .obj([
        "extensions": .array([.obj(["id": "git", "name": "Git", "enabled": true, "builtin": true])])
    ])
    _ = try await app.call("ui.publish", .obj(["state": state]))
    #expect(try await agent.call("ui.state") == state)
    #expect(
        try await agent.call("ui.open", .obj(["uri": "file:///a.swift#L3", "split": "right"])) == .obj(["delivered": 1])
    )
    #expect(
        try await waitFor {
            box.last("event.ui") == .obj(["action": "open", "uri": "file:///a.swift#L3", "split": "right"])
        })
    _ = try await agent.call("ui.command", .obj(["id": "extensions.reload"]))
    #expect(try await waitFor { box.last("event.ui") == .obj(["action": "command", "id": "extensions.reload"]) })
    await #expect(throws: RPCError.self) { try await agent.call("ui.open", .obj(["uri": "x", "split": "left"])) }

    app.close()   // the app quit: nothing to deliver to, nothing shown
    #expect(try await waitFor { (try? await agent.call("ui.open", .obj(["uri": "/a"]))) == nil })
    #expect(try await agent.call("ui.state") == .object([:]))
}

/// `kelp browser`: the app gets the request, and its answer, or what went wrong, is the agent's reply.
@Test func browserRequestsWaitForTheApp() async throws {
    let (d, agent, root) = try daemon()
    defer { d.stop() }
    await #expect(throws: RPCError.internalError("The Kelp app isn't running")) {
        try await agent.call("ui.browser", .obj(["action": "info"]))
    }
    let app = try client(root)
    let box = EventBox()
    app.onNotification = { box.add($0, $1) }
    _ = try await app.call("ui.publish", .obj(["state": .object([:])]))

    let page = Task {
        try await agent.call(
            "ui.browser",
            .obj(["action": "snapshot", "worktreeId": "w1", "args": .obj(["session": "foreign", "subagent": "a1"])]))
    }
    #expect(try await waitFor { box.last("event.ui.browser")?["action"] == "snapshot" })
    #expect(box.last("event.ui.browser")?["worktreeId"] == "w1")
    #expect(box.last("event.ui.browser")?["args"] == .object([:]))
    let first = try #require(box.last("event.ui.browser")?["request"])
    _ = try await app.call("ui.browser.reply", .obj(["request": first, "result": "- button [ref=e1]"]))
    #expect(try await page.value == "- button [ref=e1]")

    let click = Task { try await agent.call("ui.browser", .obj(["action": "click"])) }
    #expect(try await waitFor { box.last("event.ui.browser")?["request"] != first })
    let second = try #require(box.last("event.ui.browser")?["request"])
    _ = try await app.call("ui.browser.reply", .obj(["request": second, "error": "No e9 on the page now"]))
    await #expect(throws: RPCError.internalError("No e9 on the page now")) { try await click.value }
    _ = try await app.call("ui.browser.reply", .obj(["request": second, "result": "late"]))   // nobody waits: nothing happens
}

/// An agent's `kelp browser` drives the page as itself: a session (or subagent) it names in its args, another agent's,
/// is replaced with its own, so the page's card, pointer and Done don't put its work on someone else. Nor can it claim
/// the user's login.
@Test func anAgentDrivesAPageAsItselfWhateverSessionItNames() async throws {
    let (d, _, root) = try daemon()
    defer { d.stop() }
    let app = try client(root)
    let box = EventBox()
    app.onNotification = { box.add($0, $1) }
    _ = try await app.call("ui.publish", .obj(["state": .object([:])]))
    var mine = Session(worktreeId: "w1", cwd: "/tmp", command: "cat", argv: ["cat"]), other = mine
    other.id = UUID().uuidString
    mine.agent = "claude"
    other.agent = "claude"
    try d.sessions.store.save(mine)
    try d.sessions.store.save(other)
    let relay = BrowserRelay.of(d), id = mine.id
    let call = UIBrowser(
        action: .snapshot, args: .obj(["session": .string(other.id), "subagent": "a1", "yourLogin": "x.com"]))
    let page = Task { try await Sessions.$asker.withValue(id) { try await call.handle(relay, conn: -1) } }
    #expect(try await waitFor { box.last("event.ui.browser") != nil })
    let sent = try #require(box.last("event.ui.browser"))
    #expect(sent["args"]?["session"] == .string(mine.id) && sent["args"]?["subagent"] == nil)
    #expect(sent["args"]?["yourLogin"] == nil)   // only kelpd says a page gets the user's login
    _ = try await app.call("ui.browser.reply", .obj(["request": try #require(sent["request"]), "result": "ok"]))
    #expect(try await page.value == "ok")
}

/// What the app restores lives in the daemon: by key, by prefix, null deletes; a removed workspace takes its layout along.
@Test func uiStateByKeyAndPrefix() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    func get(_ k: String) async throws -> JSONValue { try await c.call("state.get", .obj(["key": .string(k)])) }
    func set(_ k: String, _ v: JSONValue) async throws {
        _ = try await c.call("state.set", .obj(["key": .string(k), "value": v]))
    }
    #expect(try await get("sidebar.order") == .null)
    try await set("sidebar.order", .array(["a", "b"]))
    try await set("layout/w1", .obj(["groups": .object([:])]))
    #expect(try await get("sidebar.order") == .array(["a", "b"]))
    #expect(
        try await c.call("state.get", .obj(["prefix": "layout/"]))
            == .obj(["layout/w1": .obj(["groups": .object([:])])]))
    try await set("sidebar.order", .null)
    #expect(try await c.call("state.get", .obj(["prefix": ""])) == .obj(["layout/w1": .obj(["groups": .object([:])])]))

    let repo: Repo = try await c.call("repo.add", .obj(["path": .string(try makeRepo())]), as: Repo.self)
    let workspace: Worktree = try await c.call(
        "workspace.create", .obj(["repoId": .string(repo.id)]), as: Worktree.self)
    let first = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.id != workspace.id })
    try await set("layout/\(workspace.id)", 1)
    try await set("layout/\(first.id)", 2)
    _ = try await c.call("worktree.remove", .obj(["id": .string(workspace.id)]))
    #expect(try await get("layout/\(workspace.id)") == .null)
    #expect(try await get("layout/\(first.id)") == 2)
    _ = try await c.call("repo.remove", .obj(["id": .string(repo.id)]))   // its workspaces go with it
    #expect(try await get("layout/\(first.id)") == .null)
    #expect(try await get("layout/w1") != .null)
}

/// Keep Mac Awake as macOS sees it: "always" keeps the screen on (a system-sleep assertion alone lets it sleep and lock),
/// "off" lets go.
@Test func keepAwakeAlwaysHoldsTheDisplay() throws {
    func held() -> [String] {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess,
            let byPID = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return [] }
        // Only the display's: other tests' daemons in this process hold system-sleep assertions while their agents work.
        return (byPID[NSNumber(value: getpid())] ?? []).compactMap { $0[kIOPMAssertionTypeKey] as? String }
            .filter { $0 == kIOPMAssertPreventUserIdleDisplaySleep }
    }
    let root = tmp()
    let d = try Daemon(root: root)
    _ = try d.settings.set("power.keepAwake", .string("always"))
    d.sessions.applyKeepAwake()
    #expect(held() == [kIOPMAssertPreventUserIdleDisplaySleep])
    _ = try d.settings.set("power.keepAwake", .string("off"))
    d.sessions.applyKeepAwake()
    #expect(held().isEmpty)
}
