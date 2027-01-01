import AgentData
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A project with a temp folder and Claude Code's chats of its own, so nothing here looks at the Mac's.
private struct Scene {
    let d: Daemon, repo: Repo, root: String, temp: String, chats: URL
    var disk: DiskUsage
    let fm = FileManager.default

    init() async throws {
        let w = try await world()
        (d, repo, root) = (w.d, w.repo, DiskUsage.real(w.repo.path))
        let base = DiskUsage.real(tmp().path)
        temp = base + "/tmp"
        chats = URL(fileURLWithPath: base + "/projects")
        disk = DiskUsage(workspaces: d.workspaces)
        (disk.temp, disk.chats, disk.derived) = (temp, chats, URL(fileURLWithPath: base + "/DerivedData"))
        try fm.createDirectory(atPath: temp, withIntermediateDirectories: true)
        try ".build/\n.claude/\n".write(toFile: root + "/.git/info/exclude", atomically: true, encoding: .utf8)
    }

    func file(_ path: String, _ text: String? = nil) throws {
        try fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (text.map { Data($0.utf8) } ?? Data(repeating: 1, count: 2 << 20)).write(to: URL(fileURLWithPath: path))
    }

    /// A Swift build in `path` made for the package at `checkout`, as `swift build --scratch-path` leaves it.
    func build(_ path: String, for checkout: String) throws {
        try file(path + "/manifest.pif", "[ { \"contents\" : { \"guid\" : \"Workspace:\(checkout)\",")
        try file(path + "/out/app")
    }

    /// A chat in `folder` whose transcript names its scratch folder. Returns the scratch folder.
    @discardableResult func chat(_ id: String, in folder: String, scratch number: String, title: String = "") throws
        -> String
    {
        let scratch = "\(temp)/claude-\(getuid())/s/\(number)"
        try file(scratch + "/scratchpad/notes")
        try file(
            chats.path + "/\(DiskUsage.claudeName(folder))/\(id).jsonl",
            """
            {"type":"attachment","attachment":{"environment":{"scratchpadDirectory":"\(scratch)/scratchpad"}}}
            {"type":"user","message":{"role":"user","content":"hi"}}
            {"type":"custom-title","customTitle":"\(title)"}

            """)
        return scratch
    }

    /// Makes everything in `path` look last changed `days` ago.
    func age(_ path: String, days: Double) throws {
        let at = [FileAttributeKey.modificationDate: Date(timeIntervalSinceNow: -days * 86400)]
        for name in (try? fm.subpathsOfDirectory(atPath: path)) ?? [] {
            try fm.setAttributes(at, ofItemAtPath: path + "/" + name)
        }
        try fm.setAttributes(at, ofItemAtPath: path)
    }

    func measured() throws -> [String: RepoDiskUsage.Item] {
        Dictionary(try disk.measure(repo).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
    }
    func exists(_ path: String) -> Bool { fm.fileExists(atPath: path) }
}

/// A build in /tmp is the project's when it says it was made for one of its checkouts, also for a worktree that is gone
/// by now. Another project's build, and one whose name only begins like this project's, aren't.
@Test func buildsMadeForTheProjectInTmpAreFound() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    try Git.run(["worktree", "add", "-q", "-b", "a", ".claude/worktrees/a"], cwd: s.root, remotes: .none)
    try s.build(s.temp + "/mine", for: s.root)
    try s.build(s.temp + "/kb/1", for: s.root + "/.claude/worktrees/a")
    try s.build(s.temp + "/kb/2", for: s.root + "/.claude/worktrees/gone")
    try s.build(s.temp + "/other", for: "/elsewhere/app")
    try s.build(s.temp + "/beside", for: s.root + "-2")
    try s.file(s.temp + "/loose/out/app")   // says nothing of whose it is
    let older = #"{"object":{"artifacts":[{"packageRef":{"kind":"root","location":"\#(s.root)"}}]}}"#
    try s.file(s.temp + "/older/workspace-state.json", older)
    try s.file(s.temp + "/older/debug/app")

    let by = try s.measured()
    let outside = by.values.filter { $0.path.hasPrefix(s.temp) }
    #expect(Set(outside.map(\.path)) == Set(["/mine", "/older", "/kb/1", "/kb/2"].map { s.temp + $0 }))
    #expect(outside.allSatisfy { $0.what == .build && $0.removable && $0.inUse == true })   // just made
    #expect(by[s.temp + "/kb/1"]?.owner == s.root + "/.claude/worktrees/a" && by[s.temp + "/kb/1"]?.orphan == false)
    #expect(by[s.temp + "/kb/2"]?.orphan == true)
}

/// Clean deletes a build for good, and of a folder in /tmp only what the build made: another build's folder and the
/// user's own file in it stay. The emptied folder stays while its checkout does, which may link to it.
@Test func cleanDeletesABuildAndNothingElseInItsFolder() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    let kb = s.temp + "/kb", gone = s.temp + "/gone"
    try s.build(kb, for: s.root)
    try s.build(kb + "/next", for: "/elsewhere/app")
    try s.file(kb + "/mine.txt", "keep")
    try s.build(gone, for: s.root + "/.claude/worktrees/gone")
    try s.build(s.temp + "/linked", for: s.root)
    try s.file(s.root + "/.build/debug/app")
    for path in [kb, gone, s.temp + "/linked", s.root + "/.build"] { try s.age(path, days: 1) }

    let paths = [kb, gone, s.temp + "/linked", s.root + "/.build"]
    var told: [DiskCleanEvent] = []
    let res = try s.disk.clean(paths + [kb + "/next", s.root, "/etc"], of: s.repo) { told.append($0) }
    #expect(res.removed == paths, "\(res)")
    #expect(res.kept.keys.sorted() == ["/etc", s.root, kb + "/next"].sorted())
    #expect(!s.exists(kb + "/out") && s.exists(kb + "/next/out/app") && s.exists(kb + "/mine.txt"))
    #expect(!s.exists(gone) && s.exists(s.temp + "/linked") && !s.exists(s.root + "/.build"))
    let left = s.d.workspaces.root.appendingPathComponent("cleaning").path
    #expect(FileManager.default.names(in: left).isEmpty)   // nothing waits to be deleted
    // Each path that went is told once, with the bytes its files took, and what stayed isn't.
    let ends = told.filter(\.gone)
    #expect(ends.map(\.path) == paths && ends.allSatisfy { $0.id == s.repo.id && $0.freed >= 2 << 20 })
}

/// What is in use stays, whatever the caller saw: a build that changed within the hour, and one a program has a file of
/// open however old it looks.
@Test func cleanLeavesWhatIsInUse() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    let fresh = s.temp + "/fresh", held = s.temp + "/held"
    for path in [fresh, held] { try s.build(path, for: s.root) }
    try s.age(held, days: 30)
    let file = try #require(FileHandle(forReadingAtPath: held + "/out/app"))
    defer { try? file.close() }
    let by = try s.measured()
    #expect(by[fresh]?.inUse == true && by[held]?.inUse == true)
    let res = try s.disk.clean([fresh, held], of: s.repo)
    #expect(res.removed.isEmpty && res.kept == [fresh: "It is in use.", held: "It is in use."])
    #expect(s.exists(fresh + "/out/app") && s.exists(held + "/out/app"))
}

/// A chat's scratch folder belongs to the chat whose transcript names it as its own, not to one that talks about it.
/// It is trash after a week, and never while it holds work.
@Test func scratchIsTrashAfterAWeekUnlessItHoldsWork() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    let old = try s.chat("1", in: s.root, scratch: "11", title: "Old one")
    let young = try s.chat("2", in: s.root, scratch: "22")
    // A long chat's title can stand past both ends that are read for the list.
    let pad = String(repeating: #"{"type":"x","t":"\#(String(repeating: "y", count: 4000))"}"# + "\n", count: 60)
    let names = #"{"scratchpadDirectory":"\#(young)/scratchpad"}"# + "\n"
    let long = pad + names + #"{"type":"ai-title","aiTitle":"Long one"}"# + "\n" + pad
    try s.file(s.chats.path + "/\(DiskUsage.claudeName(s.root))/2.jsonl", long)
    let dirty = try s.chat("3", in: s.root, scratch: "33")
    let tree = try s.chat("4", in: s.root + "/.claude/worktrees/gone", scratch: "44")
    let theirs = try s.chat("5", in: "/elsewhere/app", scratch: "55")
    let quoted = #"{"type":"user","message":{"content":"{\"scratchpadDirectory\":\"\#(theirs)/scratchpad\"}"}}"#
    try s.file(s.chats.path + "/\(DiskUsage.claudeName(s.root))/6.jsonl", quoted)
    // A transcript can name any folder: only Claude Code's own count.
    let evil = #"{"scratchpadDirectory":"\#(s.temp)/claude-\#(getuid())/../../evil/scratchpad"}"#
    try s.file(s.temp + "/../evil/scratchpad/x")
    try s.file(s.chats.path + "/\(DiskUsage.claudeName(s.root))/7.jsonl", evil)
    try Git.run(["init", "-q", dirty + "/scratchpad/repo"], cwd: s.temp, remotes: .none)
    try s.file(dirty + "/scratchpad/repo/new.txt", "work")
    try Git.run(["worktree", "add", "-q", "--detach", tree + "/scratchpad/tree"], cwd: s.root, remotes: .none)
    // Its chat goes on, so it stays however old what is in it.
    let busy = try s.chat("8", in: s.root, scratch: "88")
    try s.age(s.chats.path, days: 1)
    try s.age(s.chats.path + "/\(DiskUsage.claudeName(s.root))/8.jsonl", days: 0)
    for path in [old, dirty, tree, busy] { try s.age(path, days: 8) }
    try s.age(young, days: 6)

    let by = try s.measured()
    #expect(Set(by.values.filter { $0.what == .scratch }.map(\.path)) == [old, young, dirty, tree, busy])
    #expect(by[busy]?.inUse == true && by[old]?.inUse == false)
    #expect(by[old]?.owner == "Old one" && by[old]?.cleans() == true && by[young]?.cleans() == false)
    #expect(by[young]?.owner == "Long one")
    #expect(by[tree]?.removable == false)
    let res = try s.disk.clean([old, young, dirty, tree, theirs, busy], of: s.repo)
    #expect(res.removed == [old], "\(res)")
    #expect(res.kept[young] == "It changed this week." && res.kept[dirty] == "It holds uncommitted work.")
    #expect(res.kept[busy] == "It is in use.")
    #expect(res.kept[tree] == "A worktree is inside it." && res.kept[theirs] == "Not part of the project.")
    // The user may move a young one to the Trash by hand, and still not one with work in it.
    let moved = try s.disk.trash([young, dirty, tree], of: s.repo)
    #expect(moved.removed == [young] && Set(moved.kept.keys) == [dirty, tree], "\(moved)")
    #expect(!s.exists(old) && s.exists(dirty + "/scratchpad/repo/new.txt") && s.exists(tree) && s.exists(theirs))
}

/// By itself Kelp cleans only once told after how long, then what has been unused that long, and at once a build whose
/// worktree is gone.
@Test func kelpCleansByItselfOnlyWhatRestedLongEnough() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    try s.age(s.root, days: 30)
    for (name, age, checkout) in [
        ("gone", 0.5, s.root + "/.claude/worktrees/gone"), ("old", 9.0, s.root), ("week", 4.0, s.root),
        ("today", 0.5, s.root), ("now", 0.0, s.root + "/.claude/worktrees/gone2")
    ] {
        try s.build(s.temp + "/" + name, for: checkout)
        try s.age(s.temp + "/" + name, days: age)
    }
    let gone = try s.disk.cleanUnused(builds: 7, scratch: 0)
    #expect(Set(gone.map { ($0 as NSString).lastPathComponent }) == ["gone", "old"])
}

/// Using node_modules changes nothing in it, so while someone works in its checkout it isn't unused.
@Test func aBuildIsUsedWhileItsCheckoutIsWorkedIn() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    try "node_modules/\n".write(toFile: s.root + "/.git/info/exclude", atomically: true, encoding: .utf8)
    let modules = s.root + "/node_modules"
    try s.file(modules + "/react/index.js")
    try s.file(s.root + "/edited.js", "work")
    try s.age(s.root, days: 30)
    try s.file(s.root + "/edited.js", "more work")
    #expect(try s.measured()[modules]?.cleans() == true)   // the user may still clean it
    #expect(try s.disk.cleanUnused(builds: 3, scratch: 0).isEmpty)
    try s.age(s.root, days: 30)
    #expect(try s.disk.cleanUnused(builds: 3, scratch: 0) == [modules])
}

/// A build in /tmp moved to the Trash by hand goes as one folder under its name.
@Test func aTmpBuildGoesToTheTrashWhole() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    let name = "kb-" + UUID().uuidString
    try s.build(s.temp + "/" + name, for: s.root)
    #expect(try s.disk.trash([s.temp + "/" + name], of: s.repo).removed == [s.temp + "/" + name])
    let trash = try #require(ProcessInfo.processInfo.environment["KELP_TRASH"])
    let there = try FileManager.default.subpathsOfDirectory(atPath: trash)
    #expect(
        there.contains { $0.hasSuffix(name + "/out/app") } && there.contains { $0.hasSuffix(name + "/manifest.pif") })
}

/// The window cleans through the daemon. An agent can't, nor can it switch on cleaning by itself.
@Test func onlyTheUserCleans() async throws {
    let (d, c, _, repo) = try await world()
    defer { d.stop() }
    let build = DiskUsage.real(repo.path) + "/.build", file = build + "/debug/app", fm = FileManager.default
    try ".build/\n".write(toFile: repo.path + "/.git/info/exclude", atomically: true, encoding: .utf8)
    try fm.createDirectory(atPath: build + "/debug", withIntermediateDirectories: true)
    try Data(repeating: 1, count: 2 << 20).write(to: URL(fileURLWithPath: file))
    #expect(try await c.call(RepoDiskClean(id: repo.id, paths: [build])).kept == [build: "It is in use."])
    for path in [file, build + "/debug", build] {
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: path)
    }
    #expect(try await c.call(RepoDiskClean(id: repo.id, paths: [build])).removed == [build])
    #expect(!fm.fileExists(atPath: build))
    #expect(RepoDiskClean(id: repo.id, paths: []).fence.notForAgents != nil)
    for key in [SettingKeys.cleanBuildsAfterDays.key, SettingKeys.cleanScratchAfterDays.key] {
        #expect(SettingsSet(key: key, value: 3).fence.notForAgents != nil)
    }
    #expect(StateSet(key: Repo.notCleanedKey, value: nil).fence.onlyFromKelp != nil)
    // A repository's script adds no extension to the browser and gives no site the camera.
    for key in [StateSet.extensionsKey, StateSet.captureKey] {
        #expect(StateSet(key: key, value: nil).fence.onlyFromKelp != nil)
    }
}

/// Builds and scratch folders each go after their own time, and a project the user left out is left alone.
@Test(
    arguments: [
        (0, 7, false, ["8"]), (3, 7, false, ["build", "8"]), (3, 30, false, ["build"]), (0, 0, false, []),
        (3, 7, true, [])
    ] as [(Double, Double, Bool, Set<String>)])
func buildsAndScratchEachRestTheirOwnTime(builds: Double, scratch: Double, leftOut: Bool, goes: Set<String>)
    async throws
{
    let s = try await Scene()
    defer { s.d.stop() }
    try s.build(s.temp + "/build", for: s.root)
    try s.age(s.temp + "/build", days: 9)
    let folder = try s.chat("c", in: s.root, scratch: "8")
    try s.age(folder, days: 9)
    try s.age(s.chats.path, days: 9)
    try s.age(s.root, days: 30)
    if leftOut { try s.d.store.setDaemonState(Repo.notCleanedKey, [s.repo.id]) }
    let gone = try s.disk.cleanUnused(builds: builds, scratch: scratch)
    #expect(Set(gone.map { ($0 as NSString).lastPathComponent }) == goes)
    let kept = try s.disk.autoCleans()[s.repo.id]?.cleaned
    #expect(kept?.builds ?? 0 == (goes.contains("build") ? 1 : 0) && kept?.scratch ?? 0 == (goes.contains("8") ? 1 : 0))
}

/// What a clean by itself did is kept until another one takes something, and a failure until one works.
@Test func whatACleanByItselfDidIsKept() async throws {
    let s = try await Scene()
    defer { s.d.stop() }
    try s.age(s.root, days: 30)
    let build = s.temp + "/kb"
    try s.build(build, for: s.root)
    try s.age(build, days: 9)
    #expect(try s.disk.cleanUnused(builds: 3, scratch: 0) == [build])
    let first = try #require(try s.disk.autoCleans()[s.repo.id])
    let cleaned = try #require(first.cleaned)
    #expect(cleaned.bytes >= 2 << 20 && cleaned.builds == 1 && cleaned.inUse == 0 && first.failed == nil)
    // A daemon home that can't take the build in is a failure, and the last clean is still told.
    try s.build(build, for: s.root)
    try s.age(build, days: 9)
    let aside = s.d.workspaces.root.appendingPathComponent("cleaning")
    try? s.fm.removeItem(at: aside)
    try Data().write(to: aside)
    #expect(try s.disk.cleanUnused(builds: 3, scratch: 0).isEmpty)
    let second = try #require(try s.disk.autoCleans()[s.repo.id])
    #expect(second.failed != nil && second.cleaned == cleaned && s.exists(build + "/out/app"))
    try s.fm.removeItem(at: aside)
    try s.fm.removeItem(atPath: build)
    #expect(try s.disk.cleanUnused(builds: 3, scratch: 0).isEmpty)
    #expect(try s.disk.autoCleans()[s.repo.id] == first)
    let answer = try await s.d.direct(RepoAutoClean(id: s.repo.id))
    #expect(answer == first)
}

/// One time for both became one each: scratch was always kept a week, so it gets that or a month.
@Test(
    arguments: [
        (["disk.cleanAfterDays": 3], ["disk.cleanBuildsAfterDays": 3, "disk.cleanScratchAfterDays": 7]),
        (["disk.cleanAfterDays": 7], ["disk.cleanBuildsAfterDays": 7, "disk.cleanScratchAfterDays": 7]),
        (["disk.cleanAfterDays": 30], ["disk.cleanBuildsAfterDays": 30, "disk.cleanScratchAfterDays": 30]),
        (["disk.cleanAfterDays": 0], [:]), (["disk.cleanBuildsAfterDays": 3], nil)
    ] as [([String: JSONValue], [String: JSONValue]?)])
func theOneCleaningTimeIsSplit(was: [String: JSONValue], now: [String: JSONValue]?) {
    #expect(SettingsStore.upgraded(was) == now)
}
