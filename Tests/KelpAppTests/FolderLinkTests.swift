import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// A folder an agent printed is found as a file is: from the terminal's folder, from the home, without a diff's "a/",
/// or in the one other project that has it. A file, a word or a page is no folder.
@MainActor
@Test func aPrintedFolderIsFound() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("folder-\(UUID().uuidString)")
    let other = dir.appendingPathComponent("other").path
    try FileManager.default.createDirectory(
        at: dir.appendingPathComponent("app/Sources/Files"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: other + "/docs", withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try "".write(toFile: dir.path + "/app/Sources/App.swift", atomically: true, encoding: .utf8)
    let app = (dir.path + "/app" as NSString).standardizingPath
    let cases: [(String, String?)] = [
        ("Sources/Files/", app + "/Sources/Files"),
        ("Sources/Files.", app + "/Sources/Files"),   // a sentence's end
        ("a/Sources/Files", app + "/Sources/Files"),
        ("file://" + app + "/Sources", app + "/Sources"),
        ("docs/", (other as NSString).standardizingPath + "/docs"),
        ("Sources/App.swift", nil),
        ("Sources", nil),   // a word
        (".", nil),
        ("https://example.com/Sources/", nil)
    ]
    for (token, expected) in cases {
        #expect(TerminalPaths.folder(token, cwd: app, elsewhere: [other]) == expected, "\(token)")
    }
}

/// ⌘ over a folder names it with a "/" after it, and says Files shows it when it is in the project on screen.
@MainActor
@Test func commandOverAFolderSaysWhereItShows() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pill-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
        at: dir.appendingPathComponent("Sources"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let shown = ((dir.path + "/Sources" as NSString).standardizingPath as NSString).abbreviatingWithTildeInPath
    let cases: [(String?, String)] = [
        (dir.path, shown + "/ · Show in Files"),
        ("/elsewhere", shown + "/"),
        (nil, shown + "/")
    ]
    for (project, expected) in cases {
        #expect(TerminalPaths.shown(["Sources/"], cwd: dir.path, project: project) == expected, "\(project ?? "nil")")
    }
}

/// A folder in the project on screen shows in Files without a question; one elsewhere asks first and opens in the
/// Finder only on yes; ⌥ goes to the Finder at once.
@MainActor
@Test(
    arguments: [
        ("/tmp/kelp-bare/project/Sources", [], false, false),
        ("/tmp/kelp-bare/project", [], false, false),
        ("/tmp/kelp-bare/project-two", [], true, true),
        ("/tmp/elsewhere", [], true, true),
        ("/tmp/elsewhere", [], true, false),
        ("/tmp/kelp-bare/project/Sources", [.option], false, true)
    ] as [(String, NSEvent.ModifierFlags, Bool, Bool)])
func aFolderOpensInFilesOrAsksForTheFinder(
    path: String, flags: NSEvent.ModifierFlags, asks: Bool, opens: Bool
) async throws {
    let bare = BareApp()
    bare.app.workbench.workspaceId = bare.workspace.id
    var asked: NSAlert?, opened: [String] = []
    TerminalPaths.openFolder(
        path, flags: flags, in: bare.app,
        ask: {
            asked = $0
            return opens
        }, finder: { opened.append($0) })
    if asks { #expect(try await waitFor { asked != nil }) }
    await mainActorTurns()   // a question that shouldn't come has had its turn
    #expect((asked != nil) == asks)
    if let asked { #expect(asked.messageText == "Open “\((path as NSString).lastPathComponent)” in Finder?") }
    #expect(opened == (opens ? [path] : []))
}

/// A folder revealed in Files shows whatever was on show: the filter is cleared, the folders on the way and the
/// folder itself open, and its row is chosen. Asked before the first listing, it waits for the tree. A folder inside
/// an ignored one not read yet lights the ignored one.
extension AppOfItsOwn {
    @Test func aFolderRevealedInFilesOpensAndIsChosen() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        for folder in ["Sources/Files/Views", "build/out"] {
            try FileManager.default.createDirectory(atPath: rig.repo + "/" + folder, withIntermediateDirectories: true)
        }
        try rig.write(".gitignore", "build/\n")
        try rig.write("Sources/Files/Views/Row.swift", "x")
        try rig.write("Sources/App.swift", "x")
        let panel = FilesPanel(app: rig.app)
        rig.show(panel, 300, 500)
        panel.reveal(rig.repo + "/Sources/Files")   // before the first listing
        panel.viewWillAppear()
        @MainActor func chosen() -> String? {
            (panel.outline.item(atRow: panel.outline.selectedRow) as? FileNode)?.path
        }
        #expect(try await waitFor { chosen() == "Sources/Files" })
        let files = try #require(panel.node(at: "Sources/Files"))
        #expect(panel.outline.isItemExpanded(files))   // the folder itself opens: its "Views" shows under it

        panel.byName = true   // the name filter, without keeping the choice for other tests
        panel.search.stringValue = "App"
        panel.runSearch()
        #expect(try await waitFor { panel.nodes.first?.children?.map(\.name) == ["App.swift"] })   // narrowed
        panel.reveal(rig.repo + "/Sources/Files/Views")
        #expect(panel.search.stringValue.isEmpty && !panel.isNarrowed)
        #expect(try await waitFor { chosen() == "Sources/Files/Views" })   // once the whole tree is back

        panel.reveal(rig.repo + "/build/out")
        #expect(chosen() == "build")
        panel.reveal("/elsewhere/Sources")
        #expect(chosen() == "build")   // not under the root: nothing changes
        panel.viewDidDisappear()
    }
}

/// A row lit comes in the accent (emphasised), and goes back to the list's own selection after a moment; a row not
/// chosen, or under Reduce Motion, doesn't light.
@MainActor
@Test(arguments: [(true, false, true), (false, false, false), (true, true, false)])
func aChosenRowLightsAndSettles(selected: Bool, reduced: Bool, lights: Bool) async throws {
    Motion.pinned = reduced
    defer { Motion.pinned = nil }
    let row = ListRowView()
    row.isSelected = selected
    row.isEmphasized = false
    row.light()
    #expect(row.isEmphasized == lights)
    #expect(try await waitFor { !row.isEmphasized })
}
