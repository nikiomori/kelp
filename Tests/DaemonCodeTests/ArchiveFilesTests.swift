import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A folder of archives, made with the bsdtar that macOS has.
private struct Shelf {
    let folder = URL(fileURLWithPath: (tmp().path as NSString).resolvingSymlinksInPath)
    let downloads = HostFolders.Downloads(initialState: [:])
    var names: [String] { FileManager.default.names(in: folder.path).sorted() }

    /// Packs `files`, by path, as the archive `name` says it is, and returns where that is.
    func pack(_ name: String, _ files: [String: String], _ options: [String] = []) throws -> String {
        let from = tmp().path
        for (path, text) in files {
            // By the C calls, which leave a name's accents as they are.
            var at = from
            for part in path.split(separator: "/").dropLast() {
                at += "/" + part
                mkdir(at, 0o755)
            }
            let file = try #require(fopen(from + "/" + path, "w"))
            fputs(text, file)
            fclose(file)
        }
        return try pack(name, from: from, options)
    }
    func pack(_ name: String, from: String, _ options: [String] = []) throws -> String {
        let to = folder.appendingPathComponent(name).path
        try Subprocess.output(["/usr/bin/bsdtar", "-caf", to] + options + ["-C", from, "."], cwd: "/")
        return to
    }

    func open(
        _ archive: String, _ member: String, _ password: String? = nil, id: String = UUID().uuidString
    ) throws -> String? {
        try ArchiveFiles.open(.init(path: archive, member: member, password: password, id: id), downloads)
    }
    func unpack(_ archive: String, bytes: Int = 1, _ password: String? = nil) throws -> String? {
        try ArchiveFiles.unpack(
            .init(path: archive, bytes: bytes, password: password, id: UUID().uuidString), downloads)
    }
}

/// Text that packs to some thousand bytes, so an archive of two can be cut in the second.
private func noise() -> String { String((0..<20_000).map { _ in "abcdefghij".randomElement() ?? "a" }) }

/// Every file listed opens with its own text, whatever its name holds, from each kind of archive. The copy says which
/// archive it is from, can't be written to, and is there for the next click.
@Test(arguments: ["site.zip", "site.7z", "site.tar", "site.tar.gz", "site.tar.xz"])
func aFileOpensOutOfAnArchive(name: String) throws {
    let shelf = Shelf()
    let files = [
        "index.html": "one", "css/a.css": "two", "css/a.css.map": "three", "we[i]rd*?.txt": "four", "$^ %s.txt": "five",
        "Фай л/две строки\nвторая.txt": "six", "  lead": "seven", "-dash": "eight", "empty": ""
    ]
    let archive = try shelf.pack(name, files), listing = try ArchiveFiles.list(archive)
    #expect(listing.problem == nil)
    let listed = listing.entries.filter { $0.source != nil }
    #expect(Set(listed.map(\.path)) == Set(files.keys))
    for entry in listed {
        let source = try #require(entry.source)
        let copy = try #require(try shelf.open(archive, source), "\(entry.path)")
        #expect(try String(contentsOfFile: copy, encoding: .utf8) == files[entry.path], "\(entry.path)")
        #expect(entry.bytes == files[entry.path]?.utf8.count, "\(entry.path)")
        #expect(ArchiveCopies.origin(copy)?.archive == name && copy.hasSuffix("/\(name)/\(entry.path)"))
        #expect(access(copy, W_OK) != 0)
        #expect(try shelf.open(archive, entry.path) == copy)
    }
    #expect(throws: RPCError.self) { try shelf.open(archive, "gone.txt") }
    #expect(shelf.downloads.withLock { $0.isEmpty })
}

/// A locked archive lists its names. Without its password, or with a wrong one, nothing comes out of it and nothing
/// stays behind.
@Test(arguments: ["traditional", "aes256"]) func aLockedArchiveOpensWithItsPassword(cipher: String) throws {
    let shelf = Shelf()
    let archive = try shelf.pack(
        "locked.zip", ["a.txt": "one", "b.txt": "two"],
        ["--options", "zip:encryption=\(cipher)", "--passphrase", "se cret"])
    #expect(try ArchiveFiles.list(archive).entries.map(\.path).sorted() == ["a.txt", "b.txt"])
    for password in [nil, "wrong", ""] {
        #expect(try shelf.open(archive, "b.txt", password) == nil)
        #expect(try shelf.unpack(archive, password) == nil)
    }
    #expect(shelf.names == ["locked.zip"])
    let copy = try #require(try shelf.open(archive, "b.txt", "se cret"))
    #expect(try String(contentsOfFile: copy, encoding: .utf8) == "two")
    #expect(try shelf.unpack(archive, "se cret") == shelf.folder.path + "/locked")
    #expect(try String(contentsOfFile: shelf.folder.path + "/locked/a.txt", encoding: .utf8) == "one")
}

/// On a busy Mac the password may be asked for, and the run stopped, before the file it writes is there. The id makes
/// that so every time: it puts the file into a folder that doesn't exist.
@Test func aLockedArchiveAsksBeforeAnythingIsWritten() throws {
    let shelf = Shelf()
    let archive = try shelf.pack(
        "locked.zip", ["a.txt": "one"], ["--options", "zip:encryption=traditional", "--passphrase", "se cret"])
    #expect(try shelf.open(archive, "a.txt", id: "no/where") == nil)
}

/// A file that unpacks to more than a tab opens is stopped there, however small it is packed.
@Test func aFileTooBigToOpenIsStopped() throws {
    let shelf = Shelf(), from = tmp().path
    #expect(FileManager.default.createFile(atPath: from + "/zeros", contents: nil))
    #expect(truncate(from + "/zeros", off_t(Unopenable.openLimit) + 4096) == 0)
    let archive = try shelf.pack("bomb.zip", from: from)
    #expect {
        try shelf.open(archive, "zeros")
    } throws: { error in
        guard case .tooBig? = Unopenable(error) else { return false }
        return true
    }
}

/// The folder is named after the archive, or is the one folder in it, and never takes the place of what is there.
@Test(
    arguments: [
        ("site.zip", ["a.txt"], [], "site"), ("site.tar.gz", ["a.txt", "b/c.txt"], ["site"], "site 2"),
        ("pack.zip", ["app-1.2/a.txt", "app-1.2/b/c.txt"], [], "app-1.2"),
        ("pack.tar", ["app-1.2/a.txt"], ["app-1.2", "app-1.2 2"], "app-1.2 3")
    ] as [(String, [String], [String], String)])
func anArchiveUnpacksBesideItself(name: String, files: [String], taken: [String], made: String) throws {
    let shelf = Shelf()
    let archive = try shelf.pack(name, Dictionary(uniqueKeysWithValues: files.map { ($0, $0) }))
    for name in taken { mkdir(shelf.folder.path + "/" + name, 0o755) }
    let folder = try #require(try shelf.unpack(archive))
    #expect(folder == shelf.folder.path + "/" + made)
    #expect(shelf.names == (taken + [name, made]).sorted())
    for file in files {
        let path = file.hasPrefix(made.prefix(7) + "/") ? String(file.dropFirst(8)) : file
        #expect(try String(contentsOfFile: folder + "/" + path, encoding: .utf8) == file)
    }
    for name in taken { #expect(FileManager.default.names(in: shelf.folder.path + "/" + name) == []) }
}

/// What can't be unpacked whole leaves nothing: an archive cut short, one that climbs out of its folder, one the disk
/// has no room for, and one in a folder that can't be written in.
@Test func whatIsNotUnpackedLeavesNothing() throws {
    let shelf = Shelf(), text = noise()
    let whole = try shelf.pack("cut.zip", ["a.txt": text, "b.txt": text])
    let bytes = try Data(contentsOf: URL(fileURLWithPath: whole))
    try bytes.prefix(bytes.count * 2 / 3).write(to: URL(fileURLWithPath: whole))
    let climbs = try shelf.pack("climbs.tar", ["evil.txt": "x"], ["-s", ",^[.]/evil,../evil,"])
    #expect(try ArchiveFiles.list(climbs).entries.map(\.path) == ["../evil.txt"])
    let fine = try shelf.pack("fine.zip", ["a.txt": "x"]), names = shelf.names
    for archive in [whole, climbs] { #expect(throws: RPCError.self) { try shelf.unpack(archive) } }
    #expect(throws: RPCError.self) { try shelf.unpack(fine, bytes: .max) }
    chmod(shelf.folder.path, 0o555)
    defer { chmod(shelf.folder.path, 0o755) }
    #expect {
        try shelf.unpack(fine)
    } throws: { ($0 as? RPCError)?.message.contains("can’t write") == true }
    #expect(shelf.names == names)
    // Opened, the climbing file is kept in the copies' folder by its name alone.
    let copy = try #require(try shelf.open(climbs, "../evil.txt"))
    #expect(copy.hasSuffix("/climbs.tar/evil.txt") && Paths.inside(copy, ArchiveCopies.folder.path))
}

/// A folder the archive made read only is moved to its place all the same, and stays read only there. What came from
/// the internet is marked so when the archive is, a read-only file too.
@Test func anUnpackedFolderKeepsItsRightsAndItsOrigin() throws {
    let shelf = Shelf(), from = tmp().path, mark = "com.apple.quarantine", value = Array("0083;0;Safari;".utf8)
    mkdir(from + "/ro", 0o755)
    try "x".write(toFile: from + "/ro/a.txt", atomically: true, encoding: .utf8)
    chmod(from + "/ro/a.txt", 0o444)
    chmod(from + "/ro", 0o555)
    let archive = try shelf.pack("ro.tar", from: from)
    #expect(setxattr(archive, mark, value, value.count, 0, 0) == 0)
    let made = try #require(try shelf.unpack(archive))
    defer { for folder in [from + "/ro", made] { chmod(folder, 0o755) } }
    #expect(access(made, W_OK) != 0 && access(made + "/a.txt", W_OK) != 0)
    #expect(getxattr(made + "/a.txt", mark, nil, 0, 0, 0) > 0)
    let copy = try #require(try shelf.open(archive, "ro/a.txt"))
    #expect(getxattr(copy, mark, nil, 0, 0, 0) > 0)
}

/// An archive with nothing in it is no error. One that ends too early lists what comes before that, and what is no
/// archive, by whatever name, says so.
@Test func anArchiveThatCantBeReadSaysSo() throws {
    let shelf = Shelf()
    func list(_ name: String, _ bytes: Data) throws -> FilesArchive.Result {
        let url = shelf.folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return try ArchiveFiles.list(url.path)
    }
    #expect(try list("empty.zip", Data([0x50, 0x4B, 5, 6] + [UInt8](repeating: 0, count: 18))) == .init(entries: []))
    for (name, text) in [("page.zip", "<html>\n<body>"), ("list.tar", "#mtree\n./etc type=file contents=/etc/hosts\n")]
    {
        #expect(try list(name, Data(text.utf8)) == .init(entries: [], problem: .unreadable), "\(name)")
    }
    let text = noise()
    let whole = try Data(
        contentsOf: URL(fileURLWithPath: shelf.pack("whole.zip", ["a.txt": text, "b.txt": text])))
    let cut = try list("cut.zip", whole.prefix(whole.count * 2 / 3))
    #expect(cut.problem == .damaged && !cut.entries.isEmpty)
    #expect(throws: RPCError.self) { try ArchiveFiles.list(shelf.folder.path + "/gone.zip") }
    #expect(throws: RPCError.self) { try ArchiveFiles.list(shelf.folder.path) }
}

/// As the app asks: the list, a file, the whole archive. Cancel ends the program that works on it.
@Test func theAppReadsAnArchiveThroughTheDaemon() async throws {
    let w = try daemon(), shelf = Shelf()
    defer { w.d.stop() }
    let archive = try shelf.pack("site.zip", ["a.txt": "one"])
    let listing = try await w.c.call(FilesArchive(path: archive))
    #expect(listing == .init(entries: [.init(path: "a.txt", bytes: 3, source: "a.txt")]))
    let copy = try #require(try await w.c.call(FilesArchiveOpen(path: archive, member: "a.txt", id: "1")))
    #expect(try String(contentsOfFile: copy, encoding: .utf8) == "one")
    #expect(
        try await w.c.call(FilesArchiveUnpack(path: archive, bytes: 3, id: "2")) == shelf.folder.path + "/site")

    let works = w.d.sessions.processes.downloads
    let work = Task {
        try await onOwnThread {
            try Subprocess.run(
                ["/bin/sleep", "600"], cwd: "/", env: [:], timeLimit: 600,
                started: { pid in works.withLock { $0["3"] = pid } })
        }
    }
    #expect(try await waitFor { works.withLock { $0["3"] != nil } })
    _ = try await w.c.call(FilesArchiveCancel(id: "3"))
    let ended = try await work.value
    #expect(ended.status != 0 && !ended.timedOut)
}
