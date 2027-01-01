import AppKit
import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

/// A remote project's stand-in folder (`/srv/app` on "box") in a home of its own, and a file and a folder on this Mac.
@MainActor
private struct DropScene {
    let remotes: Remotes, project: String, file: String, folder: String

    init() throws {
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("drop-\(UUID().uuidString)")
        remotes = Remotes(home: home)
        project = home.appendingPathComponent("remote/box/app").path
        folder = home.appendingPathComponent("Desktop").path
        file = folder + "/shot 1.png"
        let fm = FileManager.default
        for dir in [project, folder] { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app")).write(
            to: URL(fileURLWithPath: project + "/" + RemoteHost.marker))
        fm.createFile(atPath: file, contents: Data("png".utf8))
    }
}

/// A file on this Mac goes to the host first; the project's own files, a folder and what isn't a file are typed as
/// they are typed today.
@MainActor
@Test func onlyAFileFromThisMacIsCopiedToTheHost() throws {
    let scene = try DropScene()
    let cases: [(String, Bool)] = [
        (scene.file, true),
        (scene.project + "/src/a.ts", false),   // the project's file: its path there
        (scene.folder, false),   // Limit: a folder keeps its path here
        (scene.folder + "/gone.png", false)
    ]
    for (path, copied) in cases {
        #expect(HostDrop.copies(path, remotes: scene.remotes) == copied, "\(path)")
    }
}

/// The paths come in the order dropped, each copied file by its path on the host, once the copy is back.
@MainActor
@Test func filesGoByTheirPathsOnTheHostInOrder() async throws {
    let scene = try DropScene()
    var asked: [[String]] = []
    let there = await HostDrop.there([scene.project + "/src/a.ts", scene.file, scene.file], remotes: scene.remotes) {
        asked.append($0)
        return ["/tmp/kelp-501/paste/shot 1.png"]
    }
    #expect(asked == [[scene.file]])
    let shot = "/tmp/kelp-501/paste/shot 1.png"
    #expect(there == ["/srv/app/src/a.ts", shot, shot])
}

/// Nothing goes when a copy failed (its banner says why), and with nothing to copy the host isn't asked.
@MainActor
@Test func aFailedCopyGivesNothing() async throws {
    let scene = try DropScene()
    #expect(await HostDrop.there([scene.file], remotes: scene.remotes) { _ in nil } == nil)
    var asked = false
    let there = await HostDrop.there([scene.project + "/README.md"], remotes: scene.remotes) { _ in
        asked = true
        return nil
    }
    #expect(there == ["/srv/app/README.md"] && !asked)
}

/// ⌘V is the key's letter, or where V is on a layout with no Latin letter there; other keys and modifiers aren't.
@MainActor
@Test func commandVIsPasteOnEveryLayout() throws {
    func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
    }
    let cases: [(String, UInt16, NSEvent.ModifierFlags, Bool)] = [
        ("v", 9, .command, true),
        ("м", 9, .command, true),   // Russian
        ("v", 47, .command, true),   // Dvorak's V
        (".", 9, .command, false),   // Dvorak's key where QWERTY has V
        ("v", 9, [.command, .shift], false),
        ("v", 9, .control, false),
        ("c", 8, .command, false)
    ]
    for (chars, code, flags, paste) in cases {
        #expect(PaneView.isPaste(try key(chars, code, flags)) == paste, "\(chars) \(code) \(flags)")
    }
}
