import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A server's folders and files as its page shows them (`host.folders`, `host.file`, `host.download`). The stand-in ssh
/// (`localSSH`) runs what goes to the host on this Mac, in a temporary folder.
private struct FolderHost {
    let remotes: Remotes, remote: RemoteHost
    /// The folder on the host, as `pwd` names it.
    let there = (tmp().path as NSString).resolvingSymlinksInPath

    init(host: String = "box") throws {
        remotes = Remotes(home: tmp(), ssh: localSSH)
        try FileManager.default.createDirectory(atPath: remotes.controlDir, withIntermediateDirectories: true)
        remote = remotes.host(host, path: "~")
    }
    func write(_ name: String, _ text: String, mode: Int = 0o644) throws {
        let path = there + "/" + name
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, mode_t(mode))
    }
    func list(_ path: String, above: Bool = false) throws -> HostListing {
        try HostFolders.list(remote, path, above: above)
    }
}

/// Folders come first, then files by name, dot files too, each with its size, owner and permissions. A link is what it
/// leads to, one that leads nowhere is neither, and what the user may not open says so.
@Test func aServersFolderIsListedAsItsUserSeesIt() throws {
    let host = try FolderHost(), fm = FileManager.default
    try host.write("b.conf", "12345")
    try host.write("A file's \"name\".txt", "x")
    try host.write(".hidden", "")
    try host.write("secrets", "s", mode: 0o000)
    try host.write("sub/inner", "")
    try host.write("shut/inner", "")
    chmod(host.there + "/shut", 0o000)
    defer { chmod(host.there + "/shut", 0o755) }
    for (link, to) in [("to-sub", "sub"), ("to-b", "b.conf"), ("nowhere", "gone")] {
        try fm.createSymbolicLink(atPath: host.there + "/" + link, withDestinationPath: to)
    }
    let listing = try host.list(host.there)
    let entries = try #require(listing.folders.first?.entries)
    #expect(listing.path == host.there && listing.user == NSUserName() && listing.folders.count == 1)
    #expect(entries.filter { $0.kind == .folder }.map(\.name) == ["shut", "sub", "to-sub"])
    #expect(
        entries.filter { $0.kind != .folder }.map(\.name)
            == [".hidden", "A file's \"name\".txt", "b.conf", "nowhere", "secrets", "to-b"])
    #expect(entries.prefix(3).allSatisfy { $0.kind == .folder })
    #expect(entries.filter { !$0.readable }.map(\.name) == ["shut", "secrets"])
    let file = try #require(entries.first { $0.name == "b.conf" }),
        link = try #require(entries.first { $0.name == "to-b" })
    #expect(file.bytes == 5 && file.mode == 0o644 && file.owner == NSUserName() && !file.group.isEmpty)
    #expect(abs(file.modified - Date().timeIntervalSince1970) < 120)
    #expect(link.kind == .file && link.bytes == 5 && link.mode == 0o644)
    #expect(entries.first { $0.name == "nowhere" }?.kind == .other)
    // Inside a folder the user may not look into there is nothing to say but that.
    #expect(try host.list(host.there + "/shut").folders == [.init(path: host.there + "/shut", entries: nil)])
}

/// A path to a file lists its folder, `above` adds every folder over it, "~" is the home there, and a path to nothing
/// says so.
@Test func aPathOnAServerOpensItsFolderAndThoseOverIt() throws {
    let host = try FolderHost()
    try host.write("etc/app/main.conf", "a")
    let deep = host.there + "/etc/app"
    let listing = try host.list(deep + "/main.conf", above: true)
    #expect(listing.path == deep + "/main.conf")
    let paths = listing.folders.map(\.path)
    #expect(paths.first == deep && paths.last == "/" && paths.count == (deep as NSString).pathComponents.count)
    #expect(listing.folders[1].entries?.map(\.name) == ["app"])
    #expect(try host.list(deep + "/").path == deep)
    #expect(try host.list("/").folders.map(\.path) == ["/"])
    #expect(try host.list("~").path.hasSuffix((NSHomeDirectory() as NSString).lastPathComponent))
    #expect(throws: RPCError.self) { try host.list(deep + "/gone") }
}

/// Without an open connection nothing is asked of the host: Kelp never dials one by itself.
@Test func aServersFoldersWaitForAConnection() throws {
    let host = try FolderHost(host: "folders-offline")
    let down = (localSSH as NSString).deletingLastPathComponent + "/down-folders-offline"
    FileManager.default.createFile(atPath: down, contents: nil)
    defer { try? FileManager.default.removeItem(atPath: down) }
    #expect(throws: RPCError.self) { try host.list("/") }
    let to = tmp().path + "/a"
    #expect(throws: RPCError.self) {
        try HostFolders.download(host.remote, "/etc/hosts", to: to, id: "1", .init(initialState: [:]))
    }
}

/// What a shown file's copy holds: all of a small one, the whole last lines of a long log, and whether it's text.
@Test(arguments: [(nil, "one\ntwo\nthree\n"), (8, "three\n"), (100, "one\ntwo\nthree\n")] as [(Int?, String)])
func aServersFileIsCopiedToShowIt(tail: Int?, copied: String) throws {
    let host = try FolderHost()
    try host.write("app.log", "one\ntwo\nthree\n")
    let shown = try FileService(remotes: host.remotes).show(host.remote, host.there + "/app.log", tail: tail)
    #expect(try String(contentsOfFile: shown.copy, encoding: .utf8) == copied)
    #expect(shown.text && RemoteHost.copied(shown.copy) == "box" && shown.copy.hasSuffix("/app.log"))
    try Data([0x1F, 0x8B, 0, 1]).write(to: URL(fileURLWithPath: host.there + "/a.bin"))
    #expect(try !FileService(remotes: host.remotes).show(host.remote, host.there + "/a.bin", tail: nil).text)
}

/// A download takes the place of what was there only when all of it has come; one that fails leaves that as it was and
/// nothing beside it.
@Test func aDownloadReplacesOnlyWhenItIsWhole() throws {
    let host = try FolderHost(), folder = tmp().path, to = folder + "/backup it's.tar"
    try host.write("backup.tar", "new")
    try "old".write(toFile: to, atomically: true, encoding: .utf8)
    let downloads = HostFolders.Downloads(initialState: [:])
    #expect(throws: RPCError.self) {
        try HostFolders.download(host.remote, host.there + "/gone.tar", to: to, id: "a", downloads)
    }
    #expect(try String(contentsOfFile: to, encoding: .utf8) == "old")
    try HostFolders.download(host.remote, host.there + "/backup.tar", to: to, id: "b", downloads)
    #expect(try String(contentsOfFile: to, encoding: .utf8) == "new")
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder) == ["backup it's.tar"])
    #expect(downloads.withLock { $0.isEmpty })
}

/// As the app asks: a folder, a file and a download by the host's name. A download that is stopped on its way fails and
/// leaves nothing behind, and a name that isn't a host's goes nowhere.
@Test func theAppReadsAServersFilesByItsName() async throws {
    _ = localSSH   // before the daemon: it reads KELP_SSH as it starts
    let w = try daemon()
    defer { w.d.stop() }
    let there = (tmp().path as NSString).resolvingSymlinksInPath, to = tmp().path
    for name in ["a.txt", "held-host.txt"] {
        try name.write(toFile: there + "/" + name, atomically: true, encoding: .utf8)
    }
    let listing = try await w.c.call(HostFoldersRead(host: "box", path: there))
    #expect(listing.folders.first?.entries?.map(\.name) == ["a.txt", "held-host.txt"])
    let file = try await w.c.call(HostFileRead(host: "box", path: there + "/a.txt"))
    #expect(try String(contentsOfFile: file.copy, encoding: .utf8) == "a.txt")
    _ = try await w.c.call(HostDownload(host: "box", path: there + "/a.txt", to: to + "/a.txt", id: "1"))
    #expect(try String(contentsOfFile: to + "/a.txt", encoding: .utf8) == "a.txt")
    await #expect(throws: RPCError.self) {
        _ = try await w.c.call(HostFoldersRead(host: "-oProxyCommand=x", path: "/"))
    }

    let held = (localSSH as NSString).deletingLastPathComponent + "/held-host"
    FileManager.default.createFile(atPath: held, contents: nil)
    defer { if FileManager.default.fileExists(atPath: held) { unlink(held) } }
    let call = HostDownload(host: "box", path: there + "/held-host.txt", to: to + "/b.txt", id: "2")
    let download = Task { try await w.c.call(call) }
    #expect(try await waitFor(10) { try FileManager.default.contentsOfDirectory(atPath: to).contains(".b.txt.2.part") })
    _ = try await w.c.call(HostDownloadCancel(id: "2"))
    await #expect(throws: RPCError.self) { _ = try await download.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: to) == ["a.txt"])
}
