import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import EditorKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private func size(_ bytes: Int) -> String { DesignKit.bytes(bytes, file: true) }

@MainActor @Test func aChangedDocumentSaysItsSizeAndWhatItWas() {
    let rows: [(old: PictureSide, new: PictureSide, says: String)] = [
        (.file(bytes: 22_000), .file(bytes: 24_000), "\(size(24_000)), was \(size(22_000))"),
        (.none, .file(bytes: 24_000), size(24_000)),
        (.file(bytes: 22_000), .none, "was \(size(22_000))"),
        (.waiting, .file(bytes: 24_000), ""),   // both at once, or the words would change under the eye
        (.file(bytes: nil), .file(bytes: 24_000), size(24_000)),
        (.file(bytes: nil), .file(bytes: nil), "")
    ]
    for row in rows { #expect(DiffFileRow.words(old: row.old, new: row.new) == row.says) }
}

extension OneAtATime {
    /// The whole way, against a real daemon and repository: a changed, a new and a deleted document have their sizes
    /// and a button for each version there is. Open New is the file itself, and Open Old git's version of it, under its
    /// own name and to read only.
    @Test func aChangedDocumentOpensAsItIsAndAsItWas() async throws {
        let rig = try await AppRig(files: [
            ".gitattributes": "*.dat binary\n", "notes.dat": "old\n", "gone.dat": "gone\n"
        ])
        defer { rig.done() }
        let main = MainWindowController(app: rig.app)
        defer { withExtendedLifetime(main) {} }
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        try rig.write("notes.dat", "newer\n")
        try FileManager.default.removeItem(atPath: rig.repo + "/gone.dat")
        try Data([0, 1, 2]).write(to: URL(fileURLWithPath: rig.repo + "/fresh.dat"))
        let vc = DiffViewController(app: rig.app)
        rig.show(vc, 900, 500)
        vc.show(worktree: rig.workspace.id)
        await vc.load()
        func row(_ name: String) -> DiffFileRow? {
            vc.rows.firstIndex(of: .diff(.binary(path: name))).flatMap {
                vc.table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? DiffFileRow
            }
        }
        let rows: [(name: String, says: String, buttons: [String])] = [
            ("notes.dat", "\(size(6)), was \(size(4))", ["Open Old", "Open New"]),
            ("gone.dat", "was \(size(5))", ["Open Old"]),
            ("fresh.dat", size(3), ["Open New"])
        ]
        for expected in rows {
            #expect(try await waitFor { row(expected.name)?.sizes.stringValue == expected.says }, "\(expected.name)")
            #expect(row(expected.name)?.allSubviews(of: NSButton.self).map(\.title) == expected.buttons)
        }

        func press(_ title: String) throws {
            click(try #require(row("notes.dat")?.allSubviews(of: NSButton.self).first { $0.title == title }))
        }
        func front() -> String { TabURI.filePath(area.layout.focusedGroup?.selectedTab?.uri ?? "").path }
        try press("Open New")
        #expect(try await waitFor { front() == rig.workspace.path + "/notes.dat" })
        try press("Open Old")
        #expect(try await waitFor { GitPicture.version(at: front()) != nil })
        let kept = front()
        #expect((kept as NSString).lastPathComponent == "notes.dat")
        #expect(!FileManager.default.isWritableFile(atPath: kept))   // another app can't write to it either
        let tab = FileTab(uri: TabURI.file(kept), app: rig.app)
        await tab.loading?.value
        #expect(tab.editor?.text == "old\n" && tab.editor?.textView.isEditable == false)

        try rig.write("notes.dat", "newest of all\n")   // git's status is the same: modified
        #expect(try await waitFor { row("notes.dat")?.sizes.stringValue == "\(size(14)), was \(size(4))" })
    }
}

/// Two versions of one file are told apart, and from the file, by git's hash on their tabs.
@MainActor @Test func aVersionsTabNamesItsHash() {
    var layout = WorkspaceLayout()
    let kept = GitPicture.versions.path + "/0123456789abcdef/report.docx"
    let tabs = [layout.add(TabURI.file(kept)), layout.add(TabURI.file("/tmp/kelp-pictures/0123456789/report.docx"))]
    let items = tabs.map { TabStrip.Item(id: $0.id, title: "report.docx", icon: nil, toolTip: nil) }
    let shown = EditorArea.disambiguated(items, tabs)
    #expect(shown[0].folder == "0123456")
    #expect(shown[1].folder != "0123456")   // a folder of that name elsewhere isn't Kelp's
}
