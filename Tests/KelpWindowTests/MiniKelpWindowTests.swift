import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// Files opened from Finder, each in a Mini window: where a file goes, one editor per file, the keys, and the button
/// that moves the file into its project.

/// A file's tab that notes what it was asked: a stand-in for the Files built-in's, which reads through the daemon.
@MainActor private final class Doc: SavableTab {
    let path: String
    let view = NSView()
    var uri: String { TabURI.file(path) }
    var title: String { (path as NSString).lastPathComponent }
    var icon: NSImage? { nil }
    var isEdited = false
    /// What `close` answers: false is Cancel in the unsaved-changes sheet.
    var closes = true
    var closeAsked = 0
    var reopenURI: String? { uri }
    init(_ uri: String) { path = TabURI.filePath(uri).path }
    func focus() {}
    func close() async -> Bool {
        closeAsked += 1
        return closes
    }
    func save() async -> Bool { true }
    func discard() {}
}

/// Folders on disk under one temporary root: the project `atlas` (two groups, `a` on screen, `b`), a repository Kelp
/// doesn't have (`site`, with `src/app.js`), and a plain folder (`Downloads/notes.txt`).
@MainActor private final class Finder {
    let app: AppModel, main: MainWindowController
    let root: String
    private let docsBox = Box<[Doc]>([])
    var wb: Workbench { app.workbench }

    init() {
        _ = testHome
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-mini-\(UUID().uuidString)")
        root = Paths.real(Self.make(made.path)) ?? made.path
        for folder in ["atlas", "site/.git", "site/src", "Downloads"] { _ = Self.make(root + "/" + folder) }
        for file in ["atlas/README.md", "site/src/app.js", "Downloads/notes.txt"] {
            FileManager.default.createFile(atPath: root + "/" + file, contents: Data())
        }
        let docs = docsBox
        let files = Builtin("test.files", "Files", "", icon: "doc") { _ in
            Contributions(tabs: [
                TabProvider(schemes: ["file"]) { uri in
                    let doc = Doc(uri)
                    docs.value.append(doc)
                    return doc
                }
            ])
        }
        app = AppModel(builtins: [files] + Builtins.tested)   // the first provider of a scheme wins
        app.extensions.reload()
        main = MainWindowController(app: app)
        app.repos = [Repo(id: "r1", name: "atlas", path: root + "/atlas")]
        app.worktrees = ["a", "b"].map {
            Worktree(id: $0, repoId: "r1", branch: "main", path: root + "/atlas", note: $0)
        }
        app.workbench.show(workspace: "a")
    }
    var made: [Doc] { docsBox.value }

    private static func make(_ path: String) -> String {
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }
    func path(_ file: String) -> String { root + "/" + file }
    func finder(_ file: String) { wb.openFromFinder([URL(fileURLWithPath: path(file))]) }
    var mini: MiniKelpWindow? { wb.miniWindows.last }
    func keys(_ mini: MiniKelpWindow?, _ has: Bool) {
        if has {
            mini?.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        } else {
            mini?.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        }
    }

    func done() {
        for mini in wb.miniWindows { mini.dismiss() }
        try? FileManager.default.removeItem(atPath: root)
    }
}

/// A value the provider's closure fills in, read by the test.
@MainActor private final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
}

/// Where a file belongs, for each kind of folder: a project's (of several groups, the one preferred), a repository
/// Kelp doesn't have, a plain folder.
@MainActor
@Test(
    arguments: [
        ("Downloads/notes.txt", [String](), nil, "Downloads", "Downloads"),
        ("site/src/app.js", [], nil, "site", "site › src"),
        ("atlas/README.md", [], "a", "atlas", "atlas"),
        ("atlas/README.md", ["b"], "b", "atlas", "atlas")
    ] as [(String, [String], String?, String, String)])
func aFileBelongsToItsProjectOrToItsFolder(
    file: String, preferring: [String], workspace: String?, folder: String, trail: String
) throws {
    let root = try #require(Paths.real(tmp().path))
    for folder in ["atlas", "site/.git", "site/src", "Downloads"] {
        try FileManager.default.createDirectory(atPath: root + "/" + folder, withIntermediateDirectories: true)
    }
    let groups = ["a", "b"].map { Worktree(id: $0, repoId: "r1", branch: "main", path: root + "/atlas", note: $0) }
    let home = FileHome.of(root + "/" + file, in: groups, preferring: preferring)
    #expect(home.workspace == workspace)
    #expect(home.folder == root + "/" + folder)
    #expect(home.trail == trail)
}

/// A new Mini window joins the one in front as a tab only when the Mac prefers tabs (System Settings), or prefers them
/// in full screen and that window is.
@MainActor
@Test(arguments: [
    (NSWindow.UserTabbingPreference.always, false, true),
    (.inFullScreen, true, true),
    (.inFullScreen, false, false),
    (.manual, true, false)
])
func aMiniKelpWindowJoinsTabsAsTheMacPrefers(preference: NSWindow.UserTabbingPreference, fullScreen: Bool, joins: Bool)
{
    #expect(MiniKelpWindow.joinsTabs(preference, fullScreen: fullScreen) == joins)
}

extension OneAtATime {
    /// A file from Finder opens in a Mini window, not as a tab of the group on screen, and a second open of it brings
    /// that window back instead of making another; so does opening it from elsewhere in Kelp.
    @Test func aFinderFileOpensInOneMiniKelpWindow() throws {
        let f = Finder()
        defer { f.done() }
        let tabs = f.wb.layouts["a"].allTabs
        f.finder("Downloads/notes.txt")
        let mini = try #require(f.mini)
        #expect(mini.path == f.path("Downloads/notes.txt") && mini.window?.isVisible == true)
        f.finder("Downloads/notes.txt")
        f.wb.open(TabURI.file(f.path("Downloads/notes.txt")))   // the Files panel, Quick Open, an agent
        #expect(f.wb.miniWindows.count == 1 && f.made.count == 1)
        #expect(f.wb.layouts["a"].allTabs == tabs)
    }

    /// A file already open in a tab, in a group not on screen, shows that tab: one file, one editor.
    @Test func aFileOpenInATabShowsThatTab() {
        let f = Finder()
        defer { f.done() }
        let uri = TabURI.file(f.path("atlas/README.md"))
        f.wb.layouts["b"].add(uri)
        f.finder("atlas/README.md")
        #expect(f.wb.miniWindows.isEmpty)
        #expect(f.wb.workspaceId == "b" && f.wb.focusedTab == uri)
    }

    /// While a Mini window has the keys, what acts on "the file in front" acts on its file, nothing acts on the main
    /// window's tabs, and ⌘W closes the Mini window once its file agrees (Cancel keeps it).
    @Test func theKeysAndCloseTabFollowTheMiniKelpWindow() async throws {
        let f = Finder()
        defer { f.done() }
        f.finder("Downloads/notes.txt")
        let mini = try #require(f.mini), doc = try #require(f.made.last)
        f.keys(mini, true)
        #expect(f.wb.focusedContent === doc && f.wb.editor == nil)
        doc.closes = false
        f.app.extensions.command("editor.closeTab")?.run([:])
        #expect(try await waitFor(3) { doc.closeAsked == 1 })
        await mainActorTurns()
        #expect(f.wb.miniWindows.count == 1)
        doc.closes = true
        f.app.extensions.command("editor.closeTab")?.run([:])
        #expect(try await waitFor(3) { f.wb.miniWindows.isEmpty })
        f.keys(mini, false)
        #expect(f.wb.editor?.workspaceId == "a")
    }

    /// Quitting asks about a Mini window's unsaved file too.
    @Test func aMiniWindowsUnsavedFileCountsWhenQuitting() throws {
        let f = Finder()
        defer { f.done() }
        f.finder("Downloads/notes.txt")
        let doc = try #require(f.made.last)
        #expect(f.wb.editedFiles.isEmpty)
        doc.isEdited = true
        #expect(f.wb.editedFiles.map(\.uri) == [doc.uri])
    }

    /// The button of a file in a project, in the window's toolbar: the very same tab moves into the project's group
    /// (its edits, cursor and undo with it), and the Mini window closes.
    @Test func theButtonMovesTheFileIntoItsProject() async throws {
        let f = Finder()
        defer { f.done() }
        f.wb.show(workspace: "b")
        f.finder("atlas/README.md")
        let mini = try #require(f.mini), doc = try #require(f.made.last)
        #expect(mini.home.workspace == "b")
        doc.isEdited = true
        let button = try #require(mini.window?.toolbar?.items.lazy.compactMap { $0.view as? NSButton }.first)
        #expect(button.title == "Show in Kelp" && button.fittingSize.width > 0)
        click(button)
        #expect(try await waitFor(3) { f.wb.miniWindows.isEmpty })
        #expect(f.wb.workspaceId == "b" && f.wb.focusedTab == doc.uri)
        #expect(f.wb.focusedContent === doc && f.made.count == 1)
        #expect(doc.view.window === f.main.window && doc.closeAsked == 0)
    }

    /// Started for a file from Finder, Kelp keeps its main window waiting until something shows a workspace or brings
    /// the main window to the front, and only once.
    @Test func theMainWindowWaitsUntilAWorkspaceIsShown() {
        let f = Finder()
        defer { f.done() }
        var revealed = 0
        f.wb.mainWaits = { revealed += 1 }
        f.finder("Downloads/notes.txt")
        #expect(revealed == 0)
        f.wb.show(workspace: "b")
        f.wb.bringToFront()
        #expect(revealed == 1)
    }

    /// Window › Merge All Windows puts every Mini window in the tabs of the one it's chosen in, and is off when they
    /// all are already.
    @Test func mergeAllWindowsPutsTheMiniWindowsInTabs() throws {
        let f = Finder()
        defer { f.done() }
        f.finder("Downloads/notes.txt")
        f.finder("site/src/app.js")
        let front = try #require(f.mini)
        let item = NSMenuItem(
            title: "Merge All Windows", action: #selector(MiniKelpWindow.mergeMiniWindows(_:)), keyEquivalent: "")
        #expect(front.validateMenuItem(item))
        front.mergeMiniWindows(nil)
        #expect(front.window?.tabbedWindows?.count == 2)
        #expect(!front.validateMenuItem(item))
    }
}
