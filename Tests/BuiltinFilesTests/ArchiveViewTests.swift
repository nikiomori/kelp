import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

private let small = [
    ArchiveEntry(path: "b.txt", bytes: 5, source: "b.txt"), ArchiveEntry(path: "css/"),
    ArchiveEntry(path: "css/a.css", bytes: 7, source: "css/a.css"), ArchiveEntry(path: "to.txt", source: "css/a.css"),
    ArchiveEntry(path: "out.txt")
]

/// Folders come first, and folders aren't counted as files. A link shows the file it leads to and no size of its own.
@Test func anArchivesEntriesMakeATree() throws {
    let tree = ArchiveTree(small)
    #expect(tree.nodes.map(\.path) == ["css", "b.txt", "out.txt", "to.txt"])
    #expect(tree.nodes.first?.children?.map(\.path) == ["css/a.css"])
    #expect(tree.files == 4 && tree.bytes == 12)
    let rows: [(path: String, size: Int?, member: String?, bytes: Int?)] = [
        ("b.txt", 5, "b.txt", 5), ("css", nil, nil, nil), ("css/a.css", 7, "css/a.css", 7),
        ("to.txt", nil, "css/a.css", 7), ("out.txt", nil, nil, nil), ("gone", nil, nil, nil)
    ]
    for row in rows {
        let source = tree.source(of: row.path)
        #expect(tree.size(of: row.path) == row.size, "\(row.path)")
        #expect(source?.member == row.member && source?.bytes == row.bytes, "\(row.path)")
    }
    let huge = ["a", "b"].map { ArchiveEntry(path: $0, bytes: .max, source: $0) }
    #expect(ArchiveTree(huge).bytes == .max, "sizes an archive lies about don't crash the sum")
}

/// The archives Kelp lists open as such; a file packed alone and a disk image don't.
@MainActor
@Test(arguments: [
    ("a.zip", true), ("a.jar", true), ("a.7z", true), ("a.tar.gz", true), ("a.TGZ", true), ("a.gz", false),
    ("a.dmg", false), ("a.txt", false)
])
func anArchiveIsShownRatherThanRead(name: String, shown: Bool) {
    #expect(Preview.canPreview(URL(fileURLWithPath: "/tmp/" + name)) == shown, "\(name)")
}

@MainActor private func rows(_ view: ArchiveView) -> [String] {
    (0..<view.outline.numberOfRows).compactMap { (view.outline.item(atRow: $0) as? FileNode)?.path }
}
@MainActor private func choose(_ path: String, in view: ArchiveView) throws {
    let row = try #require(rows(view).firstIndex(of: path), "\(path)")
    view.outline.selectRowIndexes([row], byExtendingSelection: false)
}

/// The top folders of a small archive are open at first, and those of a big one closed. When the archive is written
/// again, the folders open by then and the chosen row stay, and one that is half written changes nothing.
@MainActor @Test func anArchiveWrittenAgainKeepsItsPlace() throws {
    let bare = BareApp()
    func view(_ entries: [ArchiveEntry], _ problem: ArchiveProblem? = nil) -> ArchiveView {
        ArchiveView(path: bare.repo + "/a.zip", app: bare.app, tree: ArchiveTree(entries), problem: problem)
    }
    let many = (0..<200).map { ArchiveEntry(path: "docs/\($0).txt", bytes: 1, source: "docs/\($0).txt") }
    #expect(rows(view(many)) == ["docs"])

    let shown = view(small), bar = EditorStatusBar(url: URL(fileURLWithPath: "/tmp/a.zip"))
    shown.fill(bar)
    #expect(rows(shown) == ["css", "css/a.css", "b.txt", "out.txt", "to.txt"])
    try choose("to.txt", in: shown)
    shown.showAgain(view([], .unreadable))
    shown.showAgain(view(Array(small.prefix(1)), .damaged))
    #expect(rows(shown).count == 5)

    shown.showAgain(view(many + small))
    #expect(rows(shown) == ["css", "css/a.css", "docs", "b.txt", "out.txt", "to.txt"])
    #expect(shown.chosen?.path == "to.txt")
    #expect(words(bar).contains("204 files"))

    let broken = view([], .unreadable)
    broken.showAgain(view(small))
    #expect(rows(broken).count == 5)
}

/// A copy has no place of its own to unpack to, whether it is of a host's file or out of another archive.
@MainActor @Test func onlyAnArchiveInItsPlaceUnpacks() {
    let bare = BareApp()
    let paths = [
        ("/tmp/site.zip", true), (RemoteHost.copies(on: "devbox").path + "/0a1b2c/site.zip", false),
        (ArchiveCopies.folder.path + "/0123456789abcdef/all.zip/site.zip", false)
    ]
    for (path, unpacks) in paths {
        let view = ArchiveView(path: path, app: bare.app, tree: ArchiveTree(small))
        let bar = EditorStatusBar(url: URL(fileURLWithPath: path))
        view.fill(bar)
        #expect(words(bar).contains("Unpack") == unpacks, "\(path)")
    }
}

/// The words that show in `view`: labels and buttons.
@MainActor private func words(_ view: NSView) -> [String] {
    guard !view.isHidden else { return [] }
    let own = (view as? NSTextField)?.stringValue ?? (view as? NSButton)?.title ?? ""
    return (own.isEmpty ? [] : [own]) + view.subviews.flatMap(words)
}

extension AppOfItsOwn {
    /// Packs `files` as the archive `name` in the project, with the bsdtar that macOS has.
    private func pack(
        _ name: String, _ files: [String: String], _ options: [String] = [], in rig: AppRig
    ) throws -> String {
        let from = tmp(), to = rig.workspace.path + "/" + name
        for (path, text) in files {
            let file = from.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try Subprocess.output(["/usr/bin/bsdtar", "-caf", to] + options + ["-C", from.path, "."], cwd: "/")
        return to
    }

    /// The tab of the file at `path`, in a window that is never shown.
    private func fileTab(_ path: String, in rig: AppRig) async -> FileTab {
        let tab = FileTab(uri: TabURI.file(path), app: rig.app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = tab.view
        ArchiveWindows.kept.append(window)
        await tab.loading?.value
        return tab
    }
    private func archive(_ path: String, in rig: AppRig) async throws -> (tab: FileTab, view: ArchiveView) {
        let tab = await fileTab(path, in: rig)
        #expect(try await waitFor { tab.following?.shown is ArchiveView })
        return (tab, try #require(tab.following?.shown as? ArchiveView))
    }

    /// An archive's tab lists what is in it, says how much that is and offers to unpack it. The keys go to the list.
    @Test func anArchivesTabListsWhatIsInIt() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        for name in ["site.zip", "site.7z", "site.tar.gz"] {
            let path = try pack(name, ["css/a.css": "body {}", "read me.txt": "hello"], in: rig)
            let (tab, view) = try await archive(path, in: rig)
            #expect(rows(view) == ["css", "css/a.css", "read me.txt"], "\(name)")
            let foot = try #require(tab.following?.bar), bar = words(foot)
            for word in ["2 files", "\(bytes(12, file: true)) unpacked", "Unpack"] {
                #expect(bar.contains(word), "\(name): \(bar)")
            }
            tab.focus()
            #expect(view.window?.firstResponder === view.outline)
        }
    }

    /// Return on a file opens a copy of it to read: it can't be typed in, and its tab and path name the archive.
    @Test func aFileInAnArchiveOpensReadOnly() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let (_, view) = try await archive(try pack("site.zip", ["docs/notes.txt": "one\n"], in: rig), in: rig)
        try choose("docs/notes.txt", in: view)
        view.outline.onReturn?()
        let copy = try #require(await view.opening?.value)
        rig.app.settings.set(SettingKeys.breadcrumbs, true)
        defer { rig.app.settings.set(SettingKeys.breadcrumbs, false) }
        let tab = await fileTab(copy, in: rig)
        #expect(tab.editor?.text == "one\n" && tab.editor?.textView.isEditable == false)
        let crumbs = tab.view.allSubviews(of: Breadcrumbs.self).first?.allSubviews(of: NSButton.self).map(\.title)
        #expect(crumbs == ["site.zip", "docs", "notes.txt"])
        var layout = WorkspaceLayout()
        let tabs = [layout.add(TabURI.file(copy))]
        let item = TabStrip.Item(id: tabs[0].id, title: "notes.txt", icon: nil, toolTip: nil)
        #expect(EditorArea.disambiguated([item], tabs).first?.folder == "site.zip")

        // On a folder it opens and closes the folder.
        try choose("docs", in: view)
        view.outline.onReturn?()
        #expect(rows(view) == ["docs"])
    }

    /// A locked archive shows its names. Its password is asked for once a file is opened, again after a wrong one, and
    /// not any more after the right one. Quick Look never asks.
    @Test func aLockedArchiveAsksForItsPassword() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let options = ["--options", "zip:encryption=aes256", "--passphrase", "se cret"]
        let path = try pack("locked.zip", ["a.txt": "one", "b.txt": "two"], options, in: rig)
        let (_, view) = try await archive(path, in: rig)
        #expect(rows(view) == ["a.txt", "b.txt"])
        #expect(await view.copyToLook(at: "a.txt") == nil)
        var answers: [String?] = [nil, "wrong", "se cret"], asked: [Bool] = []
        view.askPassword = { again in
            asked.append(again)
            return answers.isEmpty ? nil : answers.removeFirst()
        }
        func open(_ name: String) async throws -> String? {
            try choose(name, in: view)
            view.outline.onReturn?()
            return await view.opening?.value
        }
        #expect(try await open("a.txt") == nil, "cancelled")
        #expect(asked == [false])
        let copy = try #require(try await open("a.txt"))
        #expect(asked == [false, false, true])
        #expect(try String(contentsOfFile: copy, encoding: .utf8) == "one")
        #expect(try await open("b.txt") != nil)
        #expect(await view.copyToLook(at: "a.txt") == copy)
        #expect(asked.count == 3)
    }

    /// Unpack makes the folder beside the archive, and a second one beside that. The button waits meanwhile.
    @Test func unpackMakesAFolderBesideTheArchive() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let path = try pack("site.zip", ["css/a.css": "body {}", "b.txt": "b"], in: rig)
        let (tab, view) = try await archive(path, in: rig)
        for folder in ["site", "site 2"] {
            let button = try #require(
                tab.following?.bar.allSubviews(of: PointerButton.self).first { $0.title == "Unpack" })
            click(button)
            #expect(!button.isEnabled)
            let made = try #require(await view.unpacking?.value)
            #expect((made as NSString).lastPathComponent == folder)
            #expect(try String(contentsOfFile: made + "/css/a.css", encoding: .utf8) == "body {}")
            #expect(button.isEnabled)
        }
    }

    /// An archive with nothing in it and one that can't be read each say so in a line, and there is nothing to unpack.
    @Test func anArchiveWithNothingToShowSaysWhy() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let empty = Data([0x50, 0x4B, 5, 6] + [UInt8](repeating: 0, count: 18))
        for (name, data, line) in [
            ("empty.zip", empty, "This archive is empty."),
            ("page.zip", Data("<html>".utf8), "Kelp can’t read this archive. It’s damaged, or not an archive.")
        ] {
            let path = rig.workspace.path + "/" + name
            try data.write(to: URL(fileURLWithPath: path))
            let (tab, view) = try await archive(path, in: rig)
            #expect(words(view).contains(line), "\(name)")
            let bar = try #require(tab.following?.bar)
            #expect(!words(bar).contains("Unpack"), "\(name)")
        }
    }
}

/// Windows the tabs sit in for a test, never shown: kept, as a view only holds its window weakly.
@MainActor private enum ArchiveWindows { static var kept: [NSWindow] = [] }
