import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// What a tab says of a file it can't show, and the buttons it offers.
@MainActor private func offered(_ view: NSView) -> (words: [String], buttons: [String]) {
    let ways = ["Open in Another App…", "Show in Finder", "Download"]
    return (
        view.allSubviews(of: NSTextField.self).map(\.stringValue).filter { !$0.isEmpty },
        view.allSubviews(of: NSButton.self).map(\.title).filter(ways.contains)
    )
}

/// What stands on the disk for a row: its bytes, its size when only that counts, or a pipe.
private enum Kept { case bytes, program, sized(Int), pipe }

extension AppOfItsOwn {
    /// No file is a dead end: one that is neither text nor something macOS shows opens in another app or in the Finder,
    /// under its folders as any file. What would run as a program is only shown in the Finder.
    @Test func aFileKelpCantShowHasWaysOn() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let cant = "Kelp Can’t Show This File", both = ["Open in Another App…", "Show in Finder"]
        let big = Unopenable.openLimit + 1
        let rows: [(name: String, kept: Kept, says: String, buttons: [String])] = [
            ("facts.sqlite", .bytes, cant, both),
            ("disk.dmg", .bytes, cant, both),
            ("system.iso", .sized(big), cant, both),   // most disk images are too big to read
            ("server.log", .sized(big), "Too big to open here", both),
            ("tool", .program, cant, ["Show in Finder"]),
            ("Main.class", .bytes, cant, ["Show in Finder"]),
            ("queue", .pipe, "Kelp opens files, not devices or pipes.", [])
        ]
        for row in rows {
            let path = rig.workspace.path + "/" + row.name
            switch row.kept {
            case .bytes, .program: try Data([0, 0xFF, 1]).write(to: URL(fileURLWithPath: path))
            case .sized(let size):
                #expect(FileManager.default.createFile(atPath: path, contents: nil))
                #expect(truncate(path, off_t(size)) == 0)   // it takes no room on the disk
            case .pipe: #expect(mkfifo(path, 0o600) == 0)
            }
            if case .program = row.kept { #expect(chmod(path, 0o755) == 0) }
            let tab = FileTab(uri: TabURI.file(path), app: rig.app)
            await tab.loading?.value
            let shown = offered(tab.view)
            #expect(shown.words.contains { $0.hasPrefix(row.says) }, "\(row.name): \(shown.words)")
            #expect(shown.buttons == row.buttons, "\(row.name)")
            #expect(tab.view.allSubviews(of: Breadcrumbs.self).count == 1, "\(row.name)")
        }
    }

    /// No Finder shows a file on a host, so it is downloaded, as it is from its server's page.
    @Test func aHostsFileKelpCantShowIsDownloaded() throws {
        _ = testHome
        let folder = URL(fileURLWithPath: Paths.root.path).appendingPathComponent(
            "remote/box/app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
            .write(to: folder.appendingPathComponent(RemoteHost.marker))
        let tab = FileTab(uri: TabURI.file(folder.path + "/facts.sqlite"), app: BareApp().app)
        #expect(offered(tab.refused(.binary)).buttons == ["Download"])
        #expect(offered(tab.refused(.special)).buttons.isEmpty)
    }
}
