import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

private func home() throws -> URL {
    let d = tmp().appendingPathComponent("ks-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

/// A file broken while Kelp wasn't running: extensions turned off stay off, a daemon starts on what last parsed, and the file,
/// the user's work in progress, isn't written over.
@Test func aBrokenFileAtStartFallsBackToTheLastGoodSettings() throws {
    let root = tmp()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let first = SettingsStore(root: root)
    _ = try first.set("extensions.disabled", .array(["bad"]))
    let file = root.appendingPathComponent("settings.json")
    try Data("{ broken".utf8).write(to: file)
    #expect(SettingsStore(root: root)["extensions.disabled"] == .array(["bad"]))
    #expect(try String(contentsOf: file, encoding: .utf8) == "{ broken")
}

/// A hand edit saved while a set was merging (an editor's save in that moment) is read again and kept, not written over
/// by the set's older copy.
@Test func aHandEditSavedWhileASetMergesIsKept() throws {
    let root = try home(), file = root.appendingPathComponent("settings.json")
    let edits = OSAllocatedUnfairLock(initialState: 0)
    let store = SettingsStore(root: root) {
        guard
            edits.withLock({ n in
                defer { n += 1 }
                return n == 0
            })
        else { return }   // the first merge only
        try? Data(#"{"editor.fontSize": 20}"#.utf8).write(to: file)
        let later = Date().addingTimeInterval(5)   // a date the set's first look can't have seen
        try? FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
    }
    let saved = try store.set("theme", .string("dark"))
    #expect(saved == ["editor.fontSize": .int(20), "theme": .string("dark")])
    #expect(SettingsStore(root: root).values == saved)   // on disk too
}

@Test func aFreshHomeStartsEmptyAndWritesTheFile() throws {
    let d = try home()
    let s = SettingsStore(root: d)
    #expect(s.values.isEmpty)
    #expect(FileManager.default.fileExists(atPath: d.appendingPathComponent("settings.json").path))
}

@Test func setKeepsKeysAndNullRemovesThem() throws {
    let d = try home()
    let s = SettingsStore(root: d)
    _ = try s.set("editor.fontSize", .int(14))
    _ = try s.set("theme", .string("nord"))
    #expect(s["editor.fontSize"]?.number == 14)
    _ = try s.set("editor.fontSize", .null)
    #expect(s["editor.fontSize"] == nil && s["theme"] == .string("nord"))
    #expect(SettingsStore(root: d)["theme"] == .string("nord"))   // it was written, not only held
}

@Test func numbersReadAsEitherIntOrDouble() throws {
    let s = SettingsStore(root: try home())
    _ = try s.set("a", .int(2))
    _ = try s.set("b", .double(2.5))
    _ = try s.set("c", .string("x"))
    #expect(s["a"]?.number == 2 && s["b"]?.number == 2.5 && s["c"]?.number == nil && s["missing"]?.number == nil)
}

@Test func aHandEditIsPickedUpButOurOwnWriteIsNot() throws {
    let d = try home()
    let s = SettingsStore(root: d)
    _ = try s.set("a", .int(1))
    #expect(!s.reloadIfChanged())   // we wrote that ourselves
    try #"{"a": 2}"#.write(to: d.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
        [.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: d.appendingPathComponent("settings.json").path)
    #expect(s.reloadIfChanged() && s["a"] == .int(2))
    #expect(!s.reloadIfChanged())   // nothing changed since
}

@Test func aFileThatDoesNotParseKeepsTheLastGoodSettings() throws {
    let d = try home()
    let s = SettingsStore(root: d)
    _ = try s.set("a", .int(1))
    let f = d.appendingPathComponent("settings.json")
    try "{ not json".write(to: f, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: f.path)
    #expect(!s.reloadIfChanged() && s["a"] == .int(1))
    try #"[1,2]"#.write(to: f, atomically: true, encoding: .utf8)   // valid JSON, wrong shape
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: f.path)
    #expect(!s.reloadIfChanged() && s["a"] == .int(1))
}

@Test func aChangeFromTheAppKeepsAHandEditMadeJustBefore() throws {
    let d = try home()
    let s = SettingsStore(root: d)
    _ = try s.set("a", .int(1))
    try #"{"a": 1, "byHand": true}"#.write(
        to: d.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)   // not polled yet
    _ = try s.set("b", .int(2))
    let back = SettingsStore(root: d)
    #expect(back["byHand"] == .bool(true) && back["b"] == .int(2) && back["a"] == .int(1))
}

@Test func aFileBeingEditedIsNeverOverwritten() throws {
    let d = try home()
    let s = SettingsStore(root: d)
    _ = try s.set("a", .int(1))
    let f = d.appendingPathComponent("settings.json")
    try "{ \"a\": 1, \"half-typed\": ".write(to: f, atomically: true, encoding: .utf8)
    #expect(throws: (any Error).self) { _ = try s.set("b", .int(2)) }
    #expect(try String(contentsOf: f, encoding: .utf8) == "{ \"a\": 1, \"half-typed\": ")   // the user's text is still there
}

@Test func settingsKeptInADotfilesRepoStayALink() throws {
    let d = try home(), dotfiles = try home()
    let real = dotfiles.appendingPathComponent("kelp-settings.json")
    try "{}".write(to: real, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: d.appendingPathComponent("settings.json"), withDestinationURL: real)
    _ = try SettingsStore(root: d).set("theme", .string("nord"))
    #expect(
        (try? FileManager.default.destinationOfSymbolicLink(atPath: d.appendingPathComponent("settings.json").path))
            != nil)   // still a link
    #expect(try String(contentsOf: real, encoding: .utf8).contains("nord"))   // and the file it points at has the change
}

@Test func aHandEditThroughTheLinkIsPickedUp() throws {
    let d = try home(), dotfiles = try home()
    let real = dotfiles.appendingPathComponent("kelp-settings.json")
    try "{}".write(to: real, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: d.appendingPathComponent("settings.json"), withDestinationURL: real)
    let s = SettingsStore(root: d)
    try #"{"theme":"edited by hand"}"#.write(to: real, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: real.path)
    #expect(s.reloadIfChanged() && s["theme"] == .string("edited by hand"))   // the file changed, not the link
}

/// Reading a setting doesn't wait for settings.json being written (a slow or network home folder): the ticker reads
/// settings twice a second for every session, and used to wait on the disk under the same lock.
@Test func readingASettingDoesntWaitForTheFile() throws {
    let s = SettingsStore(root: tmp())
    _ = try s.set("sessions.hibernateMinutes", .int(5))
    s.file.lock()   // a write in progress
    let read = DispatchSemaphore(value: 0)
    Thread.detachNewThread { if s["sessions.hibernateMinutes"]?.number == 5 { read.signal() } }
    #expect(read.wait(timeout: .now() + 2 * testSlowness) == .success)
    s.file.unlock()
}

/// The sites where agents use the user's login change one at a time on the daemon's list: sites put back at once all
/// stay. Before, each change wrote back a list read before the others had landed, and one lost the rest.
@Test func sitesChangedAtOnceAllStay() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let sites = (0..<12).map { "site\($0).com" }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for site in sites {
            let entry = AgentSites.adding(site, chat: "c", to: [])[0]
            group.addTask { _ = try await w.c.call(SettingsAgentSite(site: site, entry: entry)) }
        }
        try await group.waitForAll()
    }
    let kept = AgentSites.entries(w.d.settings[SettingKeys.agentSites]).map(\.site)
    #expect(Set(kept) == Set(sites) && kept.count == sites.count)
    _ = try await w.c.call(SettingsAgentSite(site: "site3.com"))
    #expect(!AgentSites.entries(w.d.settings[SettingKeys.agentSites]).contains { $0.site == "site3.com" })
}

/// A mistake in settings.json is found on its line, as the parser names it; a file that reads has none.
@Test(
    arguments: [
        ("{\n  \"a\": 1\n  \"b\": 2\n}\n", 3),   // a comma missing at the end of line 2
        ("{ not json", 1),
        ("{\n  \"editor.fontSize\": 14,\n  \"theme\": \"dark\"\n}\n", nil)
    ] as [(String, Int?)])
func aMistakeIsFoundOnItsLine(text: String, line: Int?) {
    #expect(SettingsStore.mistakeLine(Data(text.utf8)) == line)
}

/// `settings.set` from outside Kelp's window, against the settings the window declared: a key a letter or two from
/// one is a typo and refused with the key it meant, a value of the wrong kind is refused, and a number or true/false
/// for a text setting is its text. A key no setting is near (an extension's, Kelp's own), one settings.json holds, a
/// language's block, and removing pass.
@Test(
    arguments: [
        (
            "terminal.fontsize", JSONValue.int(14),
            "“terminal.fontsize” isn't a setting Kelp knows. Did you mean terminal.fontSize?"
        ),
        (
            "terminal.fonSize", .int(14),
            "“terminal.fonSize” isn't a setting Kelp knows. Did you mean terminal.fontSize?"
        ),
        ("terminal.fontSize", .string("big"), "“terminal.fontSize” is a number."),
        ("editor.wordWrap", .string("yes"), "“editor.wordWrap” is true or false."),
        ("workbench.theme", .array([]), "“workbench.theme” is text."),
        ("terminal.fontSize", .double(13.5), nil),
        ("usage.alertAt", .int(90), nil),
        ("myext.speed", .int(3), nil),
        ("editor.fontSiz", .int(3), nil),
        ("[markdown]", .object([:]), nil),
        ("inspector.panels", .array([]), nil)
    ] as [(String, JSONValue, String?)])
func aSetFromOutsideTheWindowIsCheckedAgainstWhatItDeclared(key: String, value: JSONValue, refusal: String?) throws {
    let store = SettingsStore(root: try home())
    _ = try store.set("editor.fontSiz", .int(9))   // already in the file: whatever it is, it's the user's
    var value = value
    #expect(store.refusal(key, &value) == nil)   // nothing declared yet: nothing to check against
    store.declared.withLock {
        $0 = [
            "terminal.fontSize": .number, "editor.wordWrap": .boolean, "workbench.theme": .text, "usage.alertAt": .text,
            "inspector.panels": .any, "editor.fontSize": .number
        ]
    }
    #expect(store.refusal(key, &value) == refusal)
    if key == "usage.alertAt" { #expect(value == .string("90")) }
}
