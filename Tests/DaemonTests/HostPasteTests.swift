import Core
import Foundation
import Testing

@testable import Daemon

/// Files pasted or dropped into a session on a host go there first (`host.paste`). The stand-in ssh (`localSSH`) runs
/// what goes to the host on this Mac, so the host's folder is a temporary one (`folder`), never this Mac's
/// /tmp/kelp-<uid>.
private struct PasteHost {
    let home = tmp(), there = tmp().path
    let remote: RemoteHost
    var folder: String { "d=\(ShellQuote.word(there))" }
    var log: String { (localSSH as NSString).deletingLastPathComponent + "/ssh.log" }

    init(host: String = "box") throws {
        let remotes = Remotes(home: home, ssh: localSSH)
        try FileManager.default.createDirectory(atPath: remotes.controlDir, withIntermediateDirectories: true)
        remote = remotes.host(host, path: there)
    }

    /// A file on this Mac named `name`, holding `text`.
    func file(_ name: String, _ text: String) throws -> String {
        let dir = tmp().path, path = dir + "/" + name
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }
}

/// Each file lands under its own name in paste/, a taken name gets the next number, and the paths come back in order.
@Test func aFileFromThisMacLandsInPasteOnTheHost() throws {
    let host = try PasteHost()
    let first = try host.file("shot.png", "one"), second = try host.file("shot.png", "two")
    let report = try host.file("it's a report.pdf", "three")
    let paths = try HostPasting.copy([first, second, report], to: host.remote, folder: host.folder)
    #expect(paths == ["shot.png", "shot 2.png", "it's a report.pdf"].map { host.there + "/paste/" + $0 })
    let landed = try paths.map { try String(contentsOfFile: $0, encoding: .utf8) }
    #expect(landed == ["one", "two", "three"])
}

/// What was pasted over a week ago goes at the next paste; what is newer stays.
@Test func aPasteRemovesWhatWasPastedOverAWeekAgo() throws {
    let host = try PasteHost(), fm = FileManager.default
    let old = host.there + "/paste/old.png", recent = host.there + "/paste/recent.png"
    try fm.createDirectory(atPath: host.there + "/paste", withIntermediateDirectories: true)
    for path in [old, recent] { try "x".write(toFile: path, atomically: true, encoding: .utf8) }
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-8 * 86400)], ofItemAtPath: old)
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-6 * 86400)], ofItemAtPath: recent)
    _ = try HostPasting.copy([try host.file("new.png", "n")], to: host.remote, folder: host.folder)
    #expect(!fm.fileExists(atPath: old) && fm.fileExists(atPath: recent))
}

/// The copy is one run over the host's connection for each file, in Kelp's own folder there: made only by and for the
/// user, its old pastes cleared, the file written to the first free name.
@Test func aPastesScriptGoesToKelpsFolderOnTheHost() throws {
    let script = HostPasting.script("a b.png")
    #expect(script.hasPrefix(HostKelp.folder) && HostKelp.folder.contains(#"d="/tmp/kelp-$(id -u)""#))
    #expect(HostKelp.folder.contains(#"[ ! -O "$d" ]"#))
    #expect(script.contains(#"find "$p" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} +"#))
    #expect(script.contains("for n in 'a b.png' 'a b 2.png' 'a b 3.png'"))
    #expect(script.hasSuffix(#"cat > "$t" && printf %s "$t""#))
    let host = try PasteHost(host: "pastes-\(UUID().uuidString.prefix(6).lowercased())")
    _ = try HostPasting.copy(
        [try host.file("a.png", "a"), try host.file("b.png", "b")], to: host.remote, folder: host.folder)
    // Each run names the folder once, in its first line (`d=…`).
    let runs = try String(contentsOfFile: host.log, encoding: .utf8).components(separatedBy: host.there).count - 1
    #expect(runs == 2)
}

/// Kelp never dials a host to paste: with no shared connection open, nothing is copied and the reason is the banner's.
@Test func aPasteWithNoConnectionCopiesNothing() throws {
    let name = "pastedown-\(UUID().uuidString.prefix(6).lowercased())"
    let host = try PasteHost(host: name)
    let down = (localSSH as NSString).deletingLastPathComponent + "/down-" + name
    FileManager.default.createFile(atPath: down, contents: nil)
    defer { try? FileManager.default.removeItem(atPath: down) }
    #expect(throws: RPCError.invalidParams("Not pasted: Kelp has no connection to \(name) open.")) {
        try HostPasting.copy([try host.file("a.png", "a")], to: host.remote, folder: host.folder)
    }
    #expect(!FileManager.default.fileExists(atPath: host.there + "/paste"))
}

/// A copy the host refuses says why, in the host's words.
@Test func aPasteTheHostRefusesSaysWhy() throws {
    let host = try PasteHost()
    #expect(throws: RPCError.invalidParams("Not pasted: Kelp couldn't copy “a.png” to box: No room left")) {
        try HostPasting.copy([try host.file("a.png", "a")], to: host.remote, folder: "echo 'no room left' >&2; exit 1")
    }
}

/// Only a session of a remote project pastes to a host; the host is the one its project is on.
@Test func onlyASessionOnAHostPastesThere() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let repo = try await c.call(RepoAddRemote(host: "box", path: try makeRepo()))
    let wt = try #require(try await c.call(WorktreeList()).first { $0.repoId == repo.id })
    let remote = try d.store.save(
        Session(worktreeId: wt.id, cwd: wt.path, command: "claude", agent: "claude", argv: []))
    #expect(try await c.call(HostPaste(sessionId: remote.id, paths: [])) == [])
    let here = try d.store.save(Session(worktreeId: "w", cwd: try makeRepo(), command: "zsh", agent: "shell", argv: []))
    await #expect(throws: RPCError.invalidParams("This session isn't on a host.")) {
        try await c.call(HostPaste(sessionId: here.id, paths: []))
    }
}
