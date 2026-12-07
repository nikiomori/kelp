import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon

/// A clone that runs stops at its cancel: git is interrupted, the clone says it was cancelled and its folder goes.
@Test func aRunningCloneIsCancelled() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let src = try makeRepo(), parent = tmp().path
    try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
    // The source's refs are a pipe nobody writes to, so git waits on them until it is stopped.
    let refs = src + "/.git/packed-refs"
    try? FileManager.default.removeItem(atPath: refs)
    #expect(mkfifo(refs, 0o600) == 0)
    let ended = OSAllocatedUnfairLock<String?>(initialState: nil)
    let clone = Task {
        do {
            _ = try await c.call(
                "repo.clone", .obj(["url": .string("file://" + src), "parent": .string(parent), "id": "slow"]))
            ended.withLock { $0 = "cloned" }
        } catch { ended.withLock { $0 = (error as? RPCError)?.message ?? "\(error)" } }
    }
    // A cancel before git runs does nothing (`Clones.cancel`), so it is asked until the clone ends.
    #expect(
        try await waitFor(20) {
            _ = try await c.call(RepoCloneCancel(id: "slow"))
            return ended.withLock { $0 } != nil
        })
    // Not cancelled: the pipe gets a writer, held till the clone ends (git finds the refs empty and goes on), so the
    // test ends here, failed, instead of waiting for good.
    let writer = open(refs, O_WRONLY | O_NONBLOCK)
    await clone.value
    if writer >= 0 { close(writer) }
    #expect(ended.withLock { $0 }?.contains("Clone cancelled") == true, "\(String(describing: ended.withLock { $0 }))")
    #expect(!FileManager.default.fileExists(atPath: parent + "/" + (src as NSString).lastPathComponent))
}

/// A kelpd outside an app (a build folder, as here) has no switch in Login Items, so it says it may stay in the
/// background.
@Test func aDaemonOutsideAnAppMayStayInTheBackground() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    #expect(try await c.call(DaemonBackgroundAllowed()))
}

/// Full Disk Access is read by opening a file only it opens: a refusal is "off", an open or a file that isn't there
/// is not. The file here is a stand-in, so the test reads nothing macOS protects.
@Test(arguments: [("readable", true), ("refused", false), ("missing", true)])
func diskAccessIsOffOnlyWhenTheFileIsRefused(file: String, granted: Bool) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent(file).path
    if file != "missing" { try Data("x".utf8).write(to: URL(fileURLWithPath: path)) }
    if file == "refused" { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path) }
    #expect(DiskAccess.opens(path) == granted)
    #expect(DiskAccess.read(probe: path).granted == granted)
}

/// kelpd answers which app macOS asks about for it, by name. Whether that app has the access depends on the Mac. Only
/// Full Disk Access opens the file it reads, and Full Disk Access is never asked for, so this asks nobody anything.
@Test func theDaemonNamesTheAppMacOSAsksAboutForIt() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    #expect(try await !c.call(DaemonDiskAccess()).app.isEmpty)
}

/// The Full Disk Access list names an app's own program by the app (Kelp.app's KelpApp is "Kelp") and any other
/// program by its own name: kelpd, which is signed on its own inside Kelp.app, or a shell.
@Test(arguments: [
    ("Kelp.app/Contents/MacOS/KelpApp", "Kelp"), ("Kelp.app/Contents/MacOS/kelpd", "kelpd"), ("bin/zsh", "zsh")
])
func theDiskAccessRowNamesWhatTheListShows(program: String, app: String) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let contents = dir.appendingPathComponent("Kelp.app/Contents")
    try FileManager.default.createDirectory(
        at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
    let plist: [String: Any] = ["CFBundleExecutable": "KelpApp", "CFBundleIdentifier": "test.kelp.\(UUID().uuidString)"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        .write(to: contents.appendingPathComponent("Info.plist"))
    for file in ["Kelp.app/Contents/MacOS/KelpApp", "Kelp.app/Contents/MacOS/kelpd", "bin/zsh"] {
        try Data().write(to: dir.appendingPathComponent(file))
    }
    #expect(DiskAccess.app(of: dir.appendingPathComponent(program).path) == app)
}

/// With the PATH given (KELP_LOGIN_PATH, as in tests) a refresh runs no shell and keeps it: `process.which` finds
/// what it found before.
@Test func aRefreshWithThePathGivenKeepsIt() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let before = try await c.call(ProcessWhich(commands: ["git"]))
    _ = try await c.call(ProcessRefreshPath())
    let after = try await c.call(ProcessWhich(commands: ["git"]))
    #expect(before["git"] != nil && after == before)
}

/// Turning on the next edit without llama.cpp says so (`noServer`), for the switch to offer the install. Left out where
/// llama-server is on the PATH: a start there would download its model (1.5 GB).
@Test(.enabled(if: LoginPath.find("llama-server") == nil)) func theNextEditWithoutLlamaCppSaysSo() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    #expect(try await c.call(EditorNextEditStart()).problem == .noServer)
}
