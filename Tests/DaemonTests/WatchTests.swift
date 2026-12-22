import Agents
import Core
import CoreServices
import Foundation
import GitKit
import Testing
import os

@testable import Daemon

/// Every notification a client heard, in order.
private final class Heard: Sendable {
    private let all = OSAllocatedUnfairLock<[(String, JSONValue)]>(initialState: [])
    func listen(_ c: RPCClient) { c.onNotification = { [self] m, p in all.withLock { $0.append((m, p)) } } }
    func events<E: RPCEvent>(_: E.Type) -> [E] {
        all.withLock { $0 }.filter { $0.0 == E.name }.compactMap { try? $0.1.decode(E.self) }
    }
}

/// Events as a save in place makes them: what a file holds changed, nothing made, removed or moved.
func saved(_ paths: String...) -> [FileWatcher.Change] {
    paths.map {
        FileWatcher.Change(
            path: $0,
            flags: FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemIsFile))
    }
}

/// A watched workspace's git comes at once, then again when its files change — and not again while nothing does.
/// Before, every panel had a watcher of its own and asked git again itself.
@Test func aWatchedWorkspacesGitIsPushedWhenItsFilesChangeAndOnlyThen() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.git, wt.id))
    #expect(try await waitFor(10) { heard.events(GitEvent.self).first?.changes == [] })
    try "new\n".write(toFile: wt.path + "/added.txt", atomically: true, encoding: .utf8)
    #expect(try await waitFor(10) { heard.events(GitEvent.self).last?.changes?.map(\.path) == ["added.txt"] })
    let seen = heard.events(GitEvent.self).count
    let key = Watches.Key(topic: .git, key: wt.id), reads = { w.d.watches.reads.withLock { $0?[key] ?? 0 } }
    let before = reads()
    try "new\n".write(toFile: wt.path + "/added.txt", atomically: true, encoding: .utf8)   // as it was: the same status
    #expect(try await waitFor(10) { reads() > before })
    _ = try await w.c.call(Ping())   // what that read pushed would have come before this answer
    #expect(heard.events(GitEvent.self).count == seen)   // nothing changes: nothing is pushed
}

/// With staged and other changes side by side the event counts each section's lines; with one section `stats` says it.
@Test func aGitEventCountsTheLinesOfEachSection() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.git, wt.id))
    try "1\n2\n".write(toFile: wt.path + "/staged.txt", atomically: true, encoding: .utf8)
    #expect(try await waitFor(10) { heard.events(GitEvent.self).last?.stats?.totalAdded == 2 })
    #expect(heard.events(GitEvent.self).last?.unstaged == nil)
    try Git.run(["add", "staged.txt"], cwd: wt.path, remotes: .none)
    try "1\n".write(toFile: wt.path + "/new.txt", atomically: true, encoding: .utf8)
    #expect(
        try await waitFor(10) {
            let event = heard.events(GitEvent.self).last
            return event?.staged?.totalAdded == 2 && event?.unstaged?.totalAdded == 1 && event?.stats?.totalAdded == 3
        })
}

/// A project made of repositories side by side is added without a git init, each repository answers git by its key,
/// and the folder's own status sums them up under their names. Before, the folder was "not a git repository".
@Test func aFolderOfRepositoriesIsAProjectOfThem() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let parent = tmp().path
    for name in ["be", "fe"] {
        try FileManager.default.moveItem(atPath: try makeRepo(), toPath: parent + "/" + name)
    }
    let project = try await w.c.call(RepoAdd(path: parent))
    #expect(project.path == Paths.real(parent))
    let wt = try #require(try await w.c.call(WorktreeList()).first { $0.repoId == project.id })
    try "new\n".write(toFile: wt.path + "/fe/added.txt", atomically: true, encoding: .utf8)
    #expect(try await w.c.call(GitStatus(id: RepoKey.of(wt.id, "fe"))).map(\.path) == ["added.txt"])
    #expect(try await w.c.call(GitStatus(id: RepoKey.of(wt.id, "be"))) == [])
    await #expect(throws: RPCError.self) { try await w.c.call(GitStatus(id: RepoKey.of(wt.id, ".."))) }
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.git, wt.id))
    #expect(
        try await waitFor(10) {
            let e = heard.events(GitEvent.self).last
            return e?.repos == ["be", "fe"] && e?.changes?.map(\.path) == ["fe/added.txt"] && e?.branches == nil
        })
}

/// A read of a workspace's databases or pages that fails is pushed with its reason, so the panel says it. Kept to the
/// log, the failure left the panel waiting for an answer that never came.
@Test func aWatchedReadThatFailsIsPushedWithItsReason() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.databases, "no-such-workspace"))
    #expect(try await waitFor(10) { heard.events(DatabasesEvent.self).last?.error?.isEmpty == false })
    #expect(heard.events(DatabasesEvent.self).last?.databases == [])
}

/// A build writing into a folder git ignores (dist/) doesn't read git again; once .gitignore stops ignoring it, it does.
@Test func whatGitIgnoresDoesntReadGitAgain() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let key = Watches.Key(topic: .git, key: wt.id)
    let heard = Heard()
    heard.listen(w.c)
    try "dist/\n".write(toFile: wt.path + "/.gitignore", atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(atPath: wt.path + "/dist/js", withIntermediateDirectories: true)
    w.c.notify(WatchStart(.git, wt.id))
    #expect(try await waitFor(10) { heard.events(GitEvent.self).first?.changes?.map(\.path) == [".gitignore"] })
    // Judged by hand, as the watch judges its events: no event says a dropped one was seen, and a read counted after
    // a wait says nothing of which event made it.
    let (_, matters) = try #require(w.d.topic(key).folder)
    let built = wt.path + "/dist/js/a.js"
    #expect(
        matters(saved(wt.path + "/src.txt")) && !matters(saved(built)) && !matters(saved(built, wt.path + "/dist/b.js"))
    )
    #expect(matters(saved(built, wt.path + "/src.txt")))   // one that counts among those that don't
    for i in 0..<5 { try "\(i)\n".write(toFile: built, atomically: true, encoding: .utf8) }
    try "\n".write(toFile: wt.path + "/.gitignore", atomically: true, encoding: .utf8)
    #expect(matters(saved(wt.path + "/.gitignore")) && matters(saved(built)))   // the rules changed: asked again
    #expect(
        try await waitFor(10) {
            heard.events(GitEvent.self).last?.changes?.contains { $0.path.hasPrefix("dist/") } == true
        })
}

/// A session's records come with rising revisions, and the reply that created it is older than all of them: an app that
/// gets the reply after an event keeps what the event said.
@Test func aSessionsRecordsComeWithRisingRevisions() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let heard = Heard()
    heard.listen(w.c)
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: "echo hi; exec sleep 30"))
    _ = try await w.c.call(SessionRename(id: s.id, title: "named"))
    #expect(try await waitFor(10) { heard.events(Session.self).contains { $0.id == s.id && $0.title == "named" } })
    let revisions = heard.events(Session.self).filter { $0.id == s.id }.compactMap(\.revision)
    #expect(revisions == revisions.sorted() && Set(revisions).count == revisions.count)
    #expect((s.revision ?? 0) >= 1 && revisions.allSatisfy { $0 > s.revision ?? 0 })
}

@Test func aPathIsInTheFoldersAboveIt() {
    #expect(IgnoredFolders.folders("a/b/c.txt") == ["a/", "a/b/"])
    #expect(IgnoredFolders.folders("c.txt").isEmpty && IgnoredFolders.folders(".git/index").isEmpty)
}

/// Two clients watching one topic share one reader; it stops after the last one stops watching or goes away.
@Test func watchersShareOneReaderThatStopsWithTheLast() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    w.d.watches.reading.withLock {
        $0.topic = { key in
            Watches.Topic { _ in (try? Wire.line(RPCNotification(PortsEvent(worktree: key.key, ports: []))), 0.2) }
        }
    }
    let a = try client(w.root), b = try client(w.root)
    let ha = Heard(), hb = Heard()
    ha.listen(a)
    hb.listen(b)
    a.notify(WatchStart(.ports, "one"))
    b.notify(WatchStart(.ports, "one"))
    #expect(try await waitFor(10) { !ha.events(PortsEvent.self).isEmpty && !hb.events(PortsEvent.self).isEmpty })
    #expect(w.d.watches.count == 1)
    a.notify(WatchStop(.ports, "one"))
    _ = try await b.call(Ping())   // after b's own connection was taken; a's stop is on its way
    #expect(try await waitFor(5) { w.d.watches.count == 1 })
    b.close()
    #expect(try await waitFor(5) { w.d.watches.count == 0 })
    // It reads every 0.2 s while anyone watches: once one started after the stop has been read twice more, the stopped
    // one's next read was due. The first read of the new one gives a read already on its way time to be counted.
    func reads(_ key: String) -> Int { w.d.watches.reads.withLock { $0?[.init(topic: .ports, key: key)] ?? 0 } }
    w.c.notify(WatchStart(.ports, "probe"))
    #expect(try await waitFor(10) { reads("probe") >= 1 })
    let before = reads("one")
    #expect(try await waitFor(10) { reads("probe") >= 3 })
    #expect(reads("one") == before)
}

/// Projects and workspaces come as records when they change, including a workspace the list itself added, and removals say
/// so: the app keeps its lists from these instead of reading them again on "something changed".
@Test func recordsArePushedAsTheyChange() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let heard = Heard()
    heard.listen(w.c)
    let wt = try await firstWorkspace(w)
    _ = try await w.c.call(WorktreeNote(id: wt.id, note: "Renamed"))
    #expect(try await waitFor(5) { heard.events(Worktree.self).contains { $0.id == wt.id && $0.note == "Renamed" } })
    let other = try await w.c.call(RepoAdd(path: try makeRepo()))   // its first workspace is made by the workspace sync
    #expect(try await waitFor(5) { heard.events(Repo.self).contains { $0.id == other.id } })
    #expect(try await waitFor(5) { heard.events(Worktree.self).contains { $0.repoId == other.id } })
    let workspace = try await w.c.call(WorkspaceCreate(repoId: w.repo.id))
    _ = try await w.c.call(WorktreeRemove(id: workspace.id))
    #expect(try await waitFor(5) { heard.events(RemovedEvent.self).contains { $0.worktree == workspace.id } })
    _ = try await w.c.call(RepoRemove(id: other.id))
    #expect(try await waitFor(5) { heard.events(RemovedEvent.self).contains { $0.repo == other.id } })
}

/// A session deleted for good (here with its workspace) says so too: the app drops it without reading the list again.
@Test func aDeletedSessionIsPushedAsRemoved() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let heard = Heard()
    heard.listen(w.c)
    let workspace = try await w.c.call(WorkspaceCreate(repoId: w.repo.id))
    let s = try await w.c.call(SessionCreate(worktreeId: workspace.id, command: "exec cat"))
    _ = try await w.c.call(WorktreeRemove(id: workspace.id))
    #expect(try await waitFor(5) { heard.events(RemovedEvent.self).contains { $0.session == s.id } })
}

/// A watch stopped and started again while its first read was still out: that read, finishing last, says nothing. It
/// used to be taken for the new watch's and pushed after the newer value, leaving the app with the old one.
@Test func aReadFromBeforeAStopIsNotPushedAfterTheNewerOne() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let heard = Heard()
    heard.listen(w.c)
    let reads = OSAllocatedUnfairLock(initialState: 0), release = OSAllocatedUnfairLock(initialState: false)
    @Sendable func line(_ used: Int) -> Data? {
        try? Wire.line(RPCNotification(ContextEvent(session: "s", usage: .init(used: used, window: 9))))
    }
    w.d.watches.reading.withLock {
        $0.topic = { _ in
            Watches.Topic { _ in
                guard
                    reads.withLock({
                        $0 += 1
                        return $0
                    }) == 1
                else { return (line(2), nil) }
                _ = try? await waitFor(10) { release.withLock { $0 } }
                return (line(1), nil)   // the first read, from before the stop
            }
        }
    }
    w.c.notify(WatchStart(.context, "s"))
    #expect(try await waitFor(5) { reads.withLock { $0 } == 1 })
    w.c.notify(WatchStop(.context, "s"))
    w.c.notify(WatchStart(.context, "s"))
    #expect(try await waitFor(5) { heard.events(ContextEvent.self).last?.usage?.used == 2 })
    release.withLock { $0 = true }
    #expect(try await waitFor(5) { w.d.watches.reads.withLock { $0?[.init(topic: .context, key: "s")] } == 2 })
    _ = try await w.c.call(Ping())   // what the old read pushed would have come before this answer
    #expect(heard.events(ContextEvent.self).map { $0.usage?.used } == [2])
}

/// A watched file's version is pushed as it changes and when it goes: the stamp `files.read` gives, nil once removed. A
/// touch is a new version (the app reads the text then, and finds it the same); a file next to it changing says nothing.
/// Two clients watching it share one watch.
@Test func aWatchedFilesVersionIsPushedAsItChangesAndGoes() async throws {
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let dir = tmp().path, path = dir + "/a.txt"
    try "one".write(toFile: path, atomically: true, encoding: .utf8)
    let heard = Heard()
    heard.listen(c)
    let other = try client(root), hearsToo = Heard()
    hearsToo.listen(other)
    c.notify(WatchStart(.file, path))
    other.notify(WatchStart(.file, path))
    func stamps() -> [FileStamp?] { heard.events(FileEvent.self).map(\.stamp) }
    let first = try await c.call(FilesRead(path: path)).stamp
    #expect(try await waitFor(10) { stamps() == [first] && hearsToo.events(FileEvent.self).map(\.stamp) == [first] })
    #expect(d.watches.count == 1)
    try "two".write(toFile: path, atomically: true, encoding: .utf8)
    let second = try await c.call(FilesRead(path: path)).stamp
    #expect(try await waitFor(10) { stamps() == [first, second] })
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: path)
    #expect(try await waitFor(10) { stamps().count == 3 && stamps().last != second })
    try "b".write(toFile: dir + "/b.txt", atomically: true, encoding: .utf8)   // its neighbour
    try FileManager.default.removeItem(atPath: path)
    #expect(try await waitFor(10) { stamps().last == .some(nil) })
    #expect(stamps().count == 4)   // nothing came for the neighbour before it
}

/// A workspace's files are pushed when the list changes, once; a file's text changing leaves the list as it was.
@Test func aWorkspacesFilesArePushedWhenTheListChanges() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.files, wt.id))
    let listed = try await w.c.call(FilesList(id: wt.id))
    #expect(try await waitFor(10) { heard.events(FilesEvent.self).map(\.paths) == [listed] })
    try "new\n".write(toFile: wt.path + "/added.txt", atomically: true, encoding: .utf8)
    #expect(try await waitFor(10) { heard.events(FilesEvent.self).last?.paths?.contains("added.txt") == true })
    try "changed\n".write(toFile: wt.path + "/added.txt", atomically: true, encoding: .utf8)
    #expect(
        try await waitFor(10) { w.d.watches.reads.withLock { $0?[Watches.Key(topic: .files, key: wt.id)] ?? 0 } >= 3 })   // read again…
    _ = try await w.c.call(Ping())   // (counted before it's compared and pushed: a push would come before this answer)
    #expect(heard.events(FilesEvent.self).count == 2)   // …not pushed, and the new file's list once
}

/// A file made, removed or moved changes the list, and so does what says what's ignored; a save in place doesn't. An
/// event that names no item (history dropped, a folder to scan again) could be anything.
@Test func whatChangesAFileList() {
    func event(_ path: String, _ flags: Int...) -> [FileWatcher.Change] {
        [FileWatcher.Change(path: path, flags: FSEventStreamEventFlags(flags.reduce(0, |)))]
    }
    let file = kFSEventStreamEventFlagItemIsFile
    for flag in [
        kFSEventStreamEventFlagItemCreated, kFSEventStreamEventFlagItemRemoved, kFSEventStreamEventFlagItemRenamed
    ] {
        #expect(Git.touchesFileList(event("/r/src/a.swift", flag, file, kFSEventStreamEventFlagItemModified)))
    }
    #expect(Git.touchesFileList(event("/r/src", kFSEventStreamEventFlagMustScanSubDirs)))
    #expect(Git.touchesFileList(event("/r/src/a.swift", 0)) && Git.touchesFileList(event("/r", 0)))
    #expect(!Git.touchesFileList(saved("/r/src/a.swift", "/r/README.md")))
    #expect(Git.touchesFileList(saved("/r/.gitignore")) && Git.touchesFileList(saved("/r/src/.gitignore")))
    #expect(
        Git.touchesFileList(saved("/r/.git/index")) && Git.touchesFileList(saved("/r/.git/HEAD"))
            && Git.touchesFileList(saved("/r/.git/info/exclude")))
    #expect(!Git.touchesFileList(saved("/r/.git/objects/ab/cd", "/r/.git/logs/HEAD", "/r/.git")))
    #expect(!Git.touchesFileList(event("/r/.git/objects/ab/cd", kFSEventStreamEventFlagItemCreated, file)))
}

/// A workspace's watches, and an open file's in a folder of it, share one FSEvents stream, which stops with the last.
@Test func aWorkspacesWatchesShareOneStream() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    try FileManager.default.createDirectory(atPath: wt.path + "/src", withIntermediateDirectories: true)
    try "x\n".write(toFile: wt.path + "/src/a.txt", atomically: true, encoding: .utf8)
    for topic in [WatchTopic.git, .files, .databases, .artifacts] { w.c.notify(WatchStart(topic, wt.id)) }
    w.c.notify(WatchStart(.file, wt.path + "/src/a.txt"))
    _ = try await w.c.call(Ping())
    #expect(try await waitFor(10) { w.d.watches.count == 5 })
    #expect(w.d.watches.streams.count == 1)
    for topic in [WatchTopic.git, .files, .databases, .artifacts] { w.c.notify(WatchStop(topic, wt.id)) }
    _ = try await w.c.call(Ping())
    #expect(try await waitFor(10) { w.d.watches.count == 1 })
    #expect(w.d.watches.streams.count == 1, "the open file's keeps it")
    w.c.notify(WatchStop(.file, wt.path + "/src/a.txt"))
    #expect(try await waitFor(10) { w.d.watches.streams.count == 0 })
}

/// Once the daemon stopped following folders, a project written after that (a late request) doesn't start watching
/// its .git again: it did, from the store's change hook on whatever thread wrote.
@Test func aProjectWrittenAfterStopIsntWatched() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    d.workspaces.stopWatching()
    _ = try await c.call("repo.add", .obj(["path": .string(try makeRepo())]))
    d.workspaces.headQueue.sync {}
    #expect(d.workspaces.heads.withLock { $0 ?? [:] }.isEmpty)
}

/// An agent's Bash commands, as its hooks tell them: in its list, pushed to whoever watches it; the one running on its
/// row; one whose end never came, stopped when its turn ends.
@Test func anAgentsCommandsAreListedAndTheRunningOneIsOnItsRow() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": "sleep 30"]), as: Session.self)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.commands, s.id))
    func hook(_ c: AgentCommand) async throws {
        _ = try await w.c.call(SessionHook(id: s.id, event: "command", command: c))
    }
    func row() async throws -> Session? {
        try await w.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    func pushed() -> [AgentCommand]? { heard.events(CommandsEvent.self).last?.commands }
    try await hook(AgentCommand(id: "a", command: "swift test"))
    #expect(try await waitFor(10) { try await row()?.running == "swift test" })
    #expect(try await waitFor(10) { pushed()?.map(\.id) == ["a"] })
    try await hook(
        AgentCommand(
            id: "a", command: "swift test", started: Date(), ended: Date(), outcome: .failed, exitCode: 1,
            output: "1 failed"))
    #expect(try await waitFor(10) { try await row()?.running == nil })
    try await hook(AgentCommand(id: "b", command: "rm -rf build"))   // its permission denied: no end comes
    #expect(try await waitFor(10) { try await row()?.running == "rm -rf build" })
    _ = try await w.c.call("session.hook", .obj(["id": .string(s.id), "event": "done"]))
    #expect(try await waitFor(10) { pushed()?.map(\.outcome) == [.failed, .stopped] })
    #expect(try await row()?.running == nil)
    let list = try await w.c.call(SessionCommands(id: s.id))
    #expect(list.first?.exitCode == 1 && list.first?.output == "1 failed")
}

/// The file an agent's tools changed, as its PostToolUse names it: pushed to whoever follows its edits, the same file
/// again too (its count moves).
@Test func anAgentsEditsArePushedToWhoeverFollowsThem() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": "sleep 30"]), as: Session.self)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.edits, s.id))
    #expect(try await waitFor(10) { heard.events(EditsEvent.self).last?.count == 0 })
    let payload: JSONValue = .obj([
        "hook_event_name": "PostToolUse", "tool_name": "Edit", "tool_input": .obj(["file_path": "/p/a.swift"])
    ])
    #expect(SessionHook.edited(of: payload) == "/p/a.swift")
    #expect(SessionHook.edited(of: .obj(["hook_event_name": "PostToolUse", "tool_name": "Bash"])) == nil)
    for _ in 0..<2 {
        var hook = SessionHook(id: s.id, event: "command", hookName: "PostToolUse")
        hook.edited = SessionHook.edited(of: payload)
        _ = try await w.c.call(hook)
    }
    #expect(
        try await waitFor(10) {
            heard.events(EditsEvent.self).last == EditsEvent(session: s.id, path: "/p/a.swift", count: 2)
        })
}

/// What's asked over the network slows down while nothing changes, up to a ceiling; a CI run going on and the local
/// clocks don't, but for a work map's, which stats every transcript behind an agent that may sit idle for hours.
@Test func pollsOfTheNetworkSlowDownWhileNothingChanges() throws {
    let d = try Daemon(root: tmp())
    func slowed(_ topic: WatchTopic, _ next: TimeInterval, quiet: Int) -> TimeInterval {
        Watches.slowed(next, quiet: quiet, from: d.topic(.init(topic: topic, key: "x")).backsOffFrom)
    }
    #expect(slowed(.pr, 60, quiet: 0) == 60)
    #expect(slowed(.pr, 60, quiet: 1) == 120)
    #expect(slowed(.pr, 60, quiet: 50) == 480)
    #expect(slowed(.ci, 120, quiet: 3) == 960)
    #expect(slowed(.issues, 120, quiet: 1) == 240)
    #expect(slowed(.ci, 10, quiet: 9) == 10)
    #expect(slowed(.git, 10, quiet: 9) == 60)
    #expect(slowed(.ports, 3, quiet: 9) == 3)
    #expect(slowed(.limits, 10, quiet: 9) == 10)
    #expect(slowed(.work, 2, quiet: 9) == 60)
}

/// Whoever looks at a subagent hears of its next step; a transcript says nothing of itself, so the topic reads it.
@Test func aSubagentsStepsArePushedToWhoWatches() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": "sleep 30"]), as: Session.self)
    let dir = tmp().appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let folder = dir.appendingPathComponent("0F/subagents")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let line =
        #"{"type":"assistant","timestamp":"2026-11-02T06:25:15.000Z","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/a.swift"}}]}}"#
    try Data((line + "\n").utf8).write(to: folder.appendingPathComponent("agent-a1.jsonl"))
    _ = try await w.c.call(
        SessionHook(id: s.id, event: "working", transcript: dir.appendingPathComponent("0F.jsonl").path))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.subagents, s.id))
    #expect(try await waitFor(10) { heard.events(SubagentsEvent.self).last?.steps.isEmpty == true })
    _ = try await w.c.call(SessionHook(id: s.id, event: "subagent", hookName: "SubagentStart", agentId: "a1"))
    #expect(try await waitFor(10) { heard.events(SubagentsEvent.self).last?.steps["a1"]?.step.tool == "Read" })
}

/// Whoever shows a chat hears of each line its agent writes, and reads the conversation with it.
@Test func aChatsConversationIsPushedAsItGrows() async throws {
    let w = try await world(agents: [
        .init(id: "claude", name: "Claude", command: "/bin/sh", args: ["-c", "exec sleep 30"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "claude"))
    let file = tmp().appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    func line(_ role: String, _ text: String) -> Data {
        Data(#"{"type":"\#(role)","timestamp":"2026-12-22T10:00:00.000Z","message":{"content":"\#(text)"}}"#.utf8)
            + Data("\n".utf8)
    }
    try line("user", "Hi").write(to: file)
    _ = try await w.c.call(SessionHook(id: s.id, event: "working", transcript: file.path))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, s.id))
    #expect(try await waitFor(10) { heard.events(ConversationEvent.self).last?.version.isEmpty == false })
    let first = heard.events(ConversationEvent.self).last?.version
    #expect(try await w.c.call(SessionConversation(id: s.id))?.turns.map(\.text) == ["Hi"])
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: line("assistant", "Hello."))
    try handle.close()
    #expect(try await waitFor(10) { heard.events(ConversationEvent.self).last?.version != first })
    #expect(try await w.c.call(SessionConversation(id: s.id))?.turns.map(\.text) == ["Hi", "Hello."])
}

/// An agent that asks something before it starts has no conversation yet, and whoever shows its chat hears that it asks.
@Test func aChatSaysItsAgentAsksBeforeItStarts() async throws {
    let w = try await world(agents: [
        .init(
            id: "claude", name: "Claude", command: "/bin/sh",
            args: ["-c", "printf 'Do you trust this folder?\\n'; exec sleep 30"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "claude"))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, s.id))
    #expect(try await waitFor(10) { heard.events(ConversationEvent.self).last?.version == "asks" })
    #expect(try await w.c.call(SessionConversation(id: s.id))?.asksFirst == true)
}

/// A workspace's artifacts are pushed as its `.kelp/artifacts` changes; its other files don't read them again.
@Test func aWorkspacesArtifactsArePushedAsTheyChange() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.artifacts, wt.id))
    #expect(try await waitFor(10) { heard.events(ArtifactsEvent.self).map(\.items) == [[]] })
    _ = try Artifacts.create(.doc, title: "Plan", root: wt.path, session: nil)
    #expect(try await waitFor(10) { heard.events(ArtifactsEvent.self).last?.items.map(\.title) == ["Plan"] })
    // Judged by hand, as the watch judges its events: no event says a dropped one was seen.
    let (_, matters) = try #require(w.d.topic(Watches.Key(topic: .artifacts, key: wt.id)).folder)
    #expect(!matters(saved(wt.path + "/other.txt")) && matters(saved(wt.path + "/\(Artifacts.folder)/plan/index.md")))
}

/// The daemon as it runs keeps no count of reads: one per key ever watched would only grow. Tests turn it on.
@Test func aRunningDaemonCountsNoReads() throws {
    let d = try Daemon(root: tmp())
    #expect(d.watches.reads.withLock { $0 } == nil)
}

/// A folder on a branch of its own says what the branch committed since its base, for the files another folder changes
/// too; the project's own folder, on the base, says nothing of it.
@Test func aBranchsGitSaysWhatItCommittedSinceItsBase() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let base = try await firstWorkspace(w)
    let fix = try await w.c.call(WorktreeCreate(repoId: base.repoId, branch: "fix", setup: false)).worktree
    try "x\n".write(toFile: fix.path + "/login.swift", atomically: true, encoding: .utf8)
    try Git.run(["add", "login.swift"], cwd: fix.path, remotes: .none)
    try Git.run(["commit", "-qm", "login"], cwd: fix.path, remotes: .none)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.git, fix.id))
    w.c.notify(WatchStart(.git, base.id))
    func event(_ id: String) -> GitEvent? { heard.events(GitEvent.self).last { $0.worktree == id } }
    #expect(try await waitFor(10) { event(fix.id)?.branchFiles == ["login.swift"] })
    #expect(event(fix.id)?.only == 1 && event(fix.id)?.dirty == false)
    #expect(try await waitFor(10) { event(base.id)?.changes != nil })
    #expect(event(base.id)?.branchFiles == nil && event(base.id)?.dirty == nil)
    // A new file: dirty, its lines counted, from the one status; the branch read as it was. Committed, it's the branch's.
    try "a\nb\n".write(toFile: fix.path + "/new.swift", atomically: true, encoding: .utf8)
    #expect(try await waitFor(10) { event(fix.id)?.dirty == true })
    #expect(event(fix.id)?.stats?.totalAdded == 2 && event(fix.id)?.branchFiles == ["login.swift"])
    try Git.run(["add", "new.swift"], cwd: fix.path, remotes: .none)
    try Git.run(["commit", "-qm", "new"], cwd: fix.path, remotes: .none)
    w.c.notify(WatchStart(.git, fix.id))   // as the app asks after its commit: the refs moved outside this folder
    #expect(try await waitFor(10) { event(fix.id)?.branchFiles == ["login.swift", "new.swift"] })
    #expect(event(fix.id)?.only == 2 && event(fix.id)?.dirty == false)
}

/// A remote project's Claude Code publishes on the host, where no hook of Kelp's runs: the pages its conversation there
/// names join the list in the project's folder here, each once, timed as the host stamped them, a file sent from the
/// host left uncopied; another chat's stay its own.
@Test func pagesPublishedOnAHostAreListed() async throws {
    _ = localSSH
    var claude = AgentManifest(id: "claude", name: "Claude Code", command: "/bin/bash", args: ["-c", "sleep 30", "x"])
    claude.sessionIdFlag = "--session-id"
    claude.resumeIdFlag = "--resume"
    let (d, c, _) = try daemon(agents: [claude])
    defer { d.stop() }
    let there = try makeRepo(), host = tmp()
    d.agentUsage.conversations.hostClaude.withLock { $0 = ShellQuote.word(host.path) }
    let repo: Repo = try await c.call("repo.addRemote", .obj(["host": "box", "path": .string(there)]), as: Repo.self)
    let workspace = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    let session = try await c.call(SessionCreate(worktreeId: workspace.id, agent: "claude"))
    let folder = host.appendingPathComponent(
        "projects/" + (try #require(Paths.real(there))).replacing(/[^A-Za-z0-9]/, with: "-"))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let transcript = folder.appendingPathComponent(session.id.lowercased() + ".jsonl")
    func call(_ id: String, _ tool: String, _ input: String, at: String) -> String {
        #"{"type":"assistant","timestamp":"\#(at)","message":{"content":[{"type":"tool_use","id":"\#(id)","#
            + #""name":"mcp__claude-artifacts__\#(tool)","input":\#(input)}]}}"#
    }
    func answer(_ id: String, _ url: String, at: String) -> String {
        #"{"type":"user","timestamp":"\#(at)","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","#
            + #""content":[{"type":"text","text":"{\"url\":\"\#(url)\"}"}]}]}}"#
    }
    func append(_ lines: [String]) throws {
        let old = (try? String(contentsOf: transcript, encoding: .utf8)) ?? ""
        try (old + lines.joined(separator: "\n") + "\n").write(to: transcript, atomically: true, encoding: .utf8)
    }
    let plan = "https://claude.ai/artifact/plan", files = "https://claude.ai/artifact/files"
    try append([
        #"{"type":"user","timestamp":"2026-11-13T10:00:00.000Z","message":{"content":"make a plan"}}"#,
        call("a", "publish_version", #"{"title":"Plan","content":"<p>one</p>"}"#, at: "2026-11-13T10:00:05.000Z"),
        answer("a", plan, at: "2026-11-13T10:00:07.250Z"),
        call(
            "b", "publish_files", #"{"title":"Files","files":[{"as":"index.html","path":"/etc/hosts"}]}"#,
            at: "2026-11-13T10:00:08.000Z"),
        answer("b", files, at: "2026-11-13T10:00:09.000Z")
    ])
    let heard = Heard()
    heard.listen(c)
    c.notify(WatchStart(.artifacts, workspace.id))   // the panel shows: its list asks the host
    // Required, not expected: the lines below index the list, and a late watch would trap the whole run there.
    let listed = try await waitFor(10) {
        heard.events(ArtifactsEvent.self).last?.items.map(\.title) == ["Files", "Plan"]
    }
    try #require(listed)
    var items = Artifacts.items(root: workspace.path)
    try #require(items.map(\.url) == [files, plan])
    #expect(items.allSatisfy { $0.session == session.id })
    #expect(items[1].created == (try Date("2026-11-13T10:00:07Z", strategy: .iso8601)).timeIntervalSince1970)
    #expect(items[0].preview == nil, "its file is on the host: /etc/hosts here is another file")
    #expect(try String(contentsOfFile: try #require(items[1].preview), encoding: .utf8) == "<p>one</p>")

    let key = Watches.Key(topic: .artifacts, key: workspace.id), reads = { d.watches.reads.withLock { $0?[key] ?? 0 } }
    #expect(try await waitFor(10) { reads() >= 2 })   // the read its own writes start is over
    // A later turn edits it: its end reads the list again; the edit is applied once, however often that happens.
    try append([
        call(
            "c", "edit_version", #"{"edits":[{"old_text":"one","new_text":"one one"}]}"#,
            at: "2026-11-13T10:05:00.000Z"),
        answer("c", plan, at: "2026-11-13T10:05:01.000Z")
    ])
    d.sessions.keepArtifactVersions(session: session.id, worktree: workspace.id, prompt: "edit it")
    #expect(try await waitFor(10) { heard.events(ArtifactsEvent.self).last?.items.first?.url == plan })
    let before = reads()
    d.sessions.keepArtifactVersions(session: session.id, worktree: workspace.id, prompt: "again")
    #expect(try await waitFor(10) { reads() > before })   // that read, too
    items = Artifacts.items(root: workspace.path)
    try #require(items.count == 2 && items[0].url == plan)
    #expect(try String(contentsOfFile: try #require(items[0].preview), encoding: .utf8) == "<p>one one</p>")
    _ = try await c.call(SessionKill(id: session.id))   // its tmux session on the "host" ends with it
}

/// A remote project's git and files are read when someone shows them, and then polled only over a connection that's
/// already open: a poll never dials the host, nor does drawing its icon.
@Test func pollsOfARemoteProjectNeverDial() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let there = try makeRepo(), host = "offline-\(UUID().uuidString.prefix(6))"
    let repo: Repo = try await c.call(
        "repo.addRemote", .obj(["host": .string(host), "path": .string(there)]), as: Repo.self)
    let workspace = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    let log = URL(fileURLWithPath: localSSH).deletingLastPathComponent().appendingPathComponent("ssh.log")
    let down = URL(fileURLWithPath: localSSH).deletingLastPathComponent().appendingPathComponent("down-" + host)
    func ranOnHost() -> Int {   // commands sent, not `-O check`; this test's own folder names them
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n")
            .filter { !$0.hasPrefix("-O") && $0.contains(there) }.count
    }
    for topic in [WatchTopic.git, .files] {
        let read = d.topic(Watches.Key(topic: topic, key: workspace.id)).read
        FileManager.default.createFile(atPath: down.path, contents: nil)
        #expect(await read(false).0 != nil, "\(topic): shown, it's read, connected or not")
        let before = ranOnHost()
        #expect(await read(false).0 == nil, "\(topic): a poll with no connection keeps what it showed")
        #expect(ranOnHost() == before, "\(topic): and runs nothing there")
        try FileManager.default.removeItem(at: down)
        #expect(await read(false).0 != nil, "\(topic): connected again, it reads")
    }
    FileManager.default.createFile(atPath: down.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: down) }
    let before = ranOnHost()
    _ = try await c.call(RepoIcon(path: repo.path))
    #expect(ranOnHost() == before, "drawing its icon dials nothing")
}

/// The page an agent's tool starts on comes on its row while the turn runs, with what it does: a page file it edits,
/// a page on claude.ai by its id, a page it answers on with `kelp artifact reply`. The next prompt takes it off.
@Test func theRowSaysWhichPageTheAgentWorksOn() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let artifacts = Artifacts.dir(root: wt.path)
    for (slug, record) in [
        ("doc", ArtifactRecord(type: "doc", title: "Doc", created: Date(), file: "doc.md")),
        ("web", ArtifactRecord(type: "page", title: "Web", created: Date(), url: "https://claude.ai/artifact/abc"))
    ] {
        var record = record
        if slug == "web" { record.serviceId = "0d3f-uuid" }
        let folder = artifacts.appendingPathComponent(slug)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: folder.appendingPathComponent("artifact.json"))
    }
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "command": "sleep 30", "cwd": .string(wt.path)]),
        as: Session.self)
    let heard = Heard()
    heard.listen(w.c)
    func touch(_ tool: String, _ input: JSONValue) async throws {
        let payload: JSONValue = .obj([
            "hook_event_name": "PreToolUse", "tool_name": .string(tool), "tool_input": input, "cwd": .string(wt.path)
        ])
        var hook = SessionHook(id: s.id, event: "command", hookName: "PreToolUse")
        hook.page = SessionHook.page(of: payload)
        _ = try await w.c.call(hook)
    }
    func page() -> SessionPage? { heard.events(Session.self).last { $0.id == s.id }?.page }
    let doc = artifacts.appendingPathComponent("doc/doc.md").path
    try await touch("Edit", .obj(["file_path": .string(doc)]))
    #expect(try await waitFor(10) { page()?.target == doc && page()?.doing == .editing })
    try await touch("mcp__claude-artifacts__read_comments", .obj(["slug": "0d3f-uuid"]))
    #expect(try await waitFor(10) { page()?.target == "https://claude.ai/artifact/abc" && page()?.doing == .reading })
    try await touch("Bash", .obj(["command": "kelp artifact reply doc 2 \"done\""]))
    #expect(try await waitFor(10) { page()?.target == doc && page()?.doing == .answering })
    #expect(SessionHook.page(of: .obj(["hook_event_name": "PreToolUse", "tool_name": "Bash"])) == nil)
    // What the agent uploads for its pages is kept in the project, by its id.
    let picture = artifacts.appendingPathComponent("web/picture.png")
    try Data("PNG".utf8).write(to: picture)
    let asset = ArtifactKeepAssets.Asset(path: picture.path, id: "ab12")
    #expect(try await w.c.call(ArtifactKeepAssets(cwd: wt.path, session: s.id, assets: [asset])) == 1)
    #expect(FileManager.default.fileExists(atPath: Artifacts.blobs(root: wt.path).appendingPathComponent("ab12").path))
    _ = try await w.c.call(
        "session.hook", .obj(["id": .string(s.id), "event": "working", "hook_event_name": "UserPromptSubmit"]))
    #expect(try await waitFor(10) { heard.events(Session.self).last { $0.id == s.id }.map { $0.page == nil } == true })
}

/// A chat keeps the pages it edited, read or answered on, each once, past the prompt that starts its next turn. A
/// subagent's count too, though its thread isn't the one on the row. A restart goes on with them, and with the pages
/// the chat made, which name the old id; one that starts the conversation afresh has none.
@Test(arguments: [true, false])
func aChatKeepsThePagesItUsed(resumes: Bool) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "command": "sleep 30", "cwd": .string(wt.path)]),
        as: Session.self)
    func page(_ title: String, by session: String?) throws -> String {
        try Artifacts.create(.doc, title: title, root: wt.path, session: session).path
    }
    let made = try page("Made", by: s.id), read = try page("Read", by: nil), asked = try page("Asked", by: nil)
    func touch(_ file: String, agent: String? = nil) async throws {
        var hook = SessionHook(id: s.id, event: "command", hookName: "PreToolUse", agentId: agent)
        hook.page = SessionHook.page(
            of: .obj([
                "hook_event_name": "PreToolUse", "tool_name": "Read", "tool_input": .obj(["file_path": .string(file)])
            ]))
        _ = try await w.c.call(hook)
    }
    func stored(_ id: String) async throws -> Session? {
        try await w.c.call(SessionList()).first { $0.id == id }
    }
    try await touch(read)
    try await touch(asked, agent: "sub-1")
    try await touch(read)
    _ = try await w.c.call(
        "session.hook", .obj(["id": .string(s.id), "event": "working", "hook_event_name": "UserPromptSubmit"]))
    #expect(try await waitFor(10) { try await stored(s.id)?.pages == [read, asked] })
    #expect(try await stored(s.id)?.page == nil)
    let again = try await w.c.call(SessionRestart(id: s.id, resume: resumes))
    #expect(again.id != s.id && again.pages == (resumes ? [read, asked, made] : nil))
}
