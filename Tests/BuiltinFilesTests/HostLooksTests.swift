import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// Space on a file of a project on a host: the panel waits (nil) until the file is copied here, then shows the copy.
/// Files passed by with ↓ aren't copied, one that couldn't be isn't asked for again and again, and opening the panel
/// again reads the file anew.
@MainActor
@Test func aHostsFileIsCopiedToBeLookedAt() async throws {
    var asked: [String] = [], came = 0
    let looks = HostLooks { path in
        asked.append(path)
        return path == "/p/gone.pdf" ? nil : "/copies" + path
    } came: {
        came += 1
    }
    #expect(looks.copy(of: "/p/a.pdf") == nil && looks.copy(of: "/p/b.pdf") == nil)
    await looks.copying?.value
    #expect(asked == ["/p/b.pdf"] && came == 1)
    #expect(looks.copy(of: "/p/b.pdf")?.path == "/copies/p/b.pdf")

    #expect(looks.copy(of: "/p/gone.pdf") == nil)
    await looks.copying?.value
    #expect(looks.copy(of: "/p/gone.pdf") == nil && asked.count == 2 && came == 1)

    looks.forget()
    #expect(looks.copy(of: "/p/b.pdf") == nil, "the file may have changed on its host")
    await looks.copying?.value
    #expect(asked.count == 3 && came == 2)
}

/// Space asks for the copy of a host's file, nil while that is on its way, and has nothing to show of a host's folder.
/// The panel was given the host's path, where this Mac has no file, and stayed empty.
@MainActor @Test func spaceOnAHostsFileWaitsForItsCopy() throws {
    _ = testHome
    for (parent, isHosts) in [("remote/box", true), ("elsewhere", false)] {
        let folder = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("\(parent)/app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
            .write(to: folder.appendingPathComponent(RemoteHost.marker))
        let panel = FilesPanel(app: AppModel(builtins: []))
        panel.loadViewIfNeeded()
        panel.worktree = Worktree(id: "w", repoId: "r", branch: "main", path: folder.path)
        panel.nodes = FileNode.tree(["a.pdf", "docs/b.pdf"])
        panel.outline.reloadData()
        func looked(_ path: String) throws -> [URL?] {
            let row = try #require(
                (0..<panel.outline.numberOfRows).first { (panel.outline.item(atRow: $0) as? FileNode)?.path == path })
            panel.outline.selectRowIndexes([row], byExtendingSelection: false)
            return panel.looked
        }
        #expect(try looked("a.pdf").map { $0?.path } == [isHosts ? nil : folder.path + "/a.pdf"])
        #expect(try looked("docs").count == (isHosts ? 0 : 1))
        panel.hostLooks.forget()   // before the host is asked
    }
}
