import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

@Test func aNameSearchIsWordsAPathMustHold() {
    let f = NameFilter("swift daemon !test")
    #expect(f.matches("Sources/Daemon/LSP/LSPHost.swift", changed: false))
    #expect(!f.matches("Tests/DaemonTests/x.swift", changed: false))   // left out
    #expect(!f.matches("Sources/Daemon/README.md", changed: false))   // not every word
    #expect(NameFilter("Sources/Daemon/").matches("sources/daemon/a", changed: false))
    // A name on disk with й decomposed (и + combining breve) is found by the й typed, upper case too.
    #expect(NameFilter("Й").matches("docs/\u{0438}\u{0306}ога.md", changed: false))
    #expect(NameFilter("\u{0438}\u{0306}").matches("docs/йога.md", changed: false))
}

@Test func changedKeepsWhatGitTouched() {
    let f = NameFilter(":changed swift")
    #expect(f.matches("a.swift", changed: true))
    #expect(!f.matches("a.swift", changed: false))
    #expect(NameFilter(" ").isEmpty)
    #expect(!NameFilter("!").isEmpty)   // a lone ! is a word like any other
}

extension OneAtATime {
    /// The tree narrows in place, folders keeping their shape and open; emptying the field brings it all back.
    @Test func aNameSearchNarrowsTheTreeInPlace() async throws {
        _ = NSApplication.shared
        let byName = UserDefaults.standard.object(forKey: "files.searchByName")   // the process's: put back as found
        defer { UserDefaults.standard.set(byName, forKey: "files.searchByName") }
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        try FileManager.default.createDirectory(atPath: rig.repo + "/src/deep", withIntermediateDirectories: true)
        for f in ["src/deep/server.swift", "src/other.txt", "readme.md"] { try rig.write(f, "x") }
        let panel = FilesPanel(app: rig.app)
        rig.show(panel, 300, 500)
        panel.viewWillAppear()
        #expect(try await waitFor { !(panel.outline.numberOfRows == 0) })
        #expect(panel.outline.numberOfRows == 2)   // readme and src, shut

        panel.searchBy(name: true)
        panel.search.stringValue = "server !zz"
        panel.narrowTree()
        await panel.narrowing?.value   // found off the main thread
        let shown = (0..<panel.outline.numberOfRows).compactMap { (panel.outline.item(atRow: $0) as? FileNode)?.name }
        #expect(shown == ["src", "deep", "server.swift"])
        #expect(panel.isNarrowed)

        panel.search.stringValue = ""
        panel.narrowTree()
        #expect(panel.outline.numberOfRows == 3)   // the whole tree is worked out off the main thread too
        await panel.narrowing?.value
        #expect(panel.outline.numberOfRows == 2)
        #expect(!panel.isNarrowed)
    }

    /// Each letter makes the outline fill the rows it has, as making them anew took longer than a frame; a file that
    /// comes meanwhile is found off the main thread, as a letter's are.
    @Test func aLetterFillsTheRowsOnScreen() async throws {
        _ = NSApplication.shared
        let names = (0..<30).map { $0 < 4 ? "ab\($0).txt" : "b\($0).txt" }
        let rig = try await AppRig(files: Dictionary(uniqueKeysWithValues: names.map { ($0, "x") }))
        defer { rig.done() }
        let panel = FilesPanel(app: rig.app)
        rig.show(panel, 300, 500)
        panel.viewWillAppear()
        defer { panel.viewDidDisappear() }
        #expect(try await waitFor { panel.outline.numberOfRows == 30 })
        panel.byName = true   // without keeping the choice for other tests
        func narrowed(to text: String) async -> [FileRowCell] {
            panel.search.stringValue = text
            panel.narrowTree()
            await panel.narrowing?.value
            panel.outline.layoutSubtreeIfNeeded()
            return (0..<panel.outline.numberOfRows).compactMap {
                panel.outline.view(atColumn: 0, row: $0, makeIfNecessary: false) as? FileRowCell
            }
        }
        let before = await narrowed(to: "b"), after = await narrowed(to: "ab")
        #expect(after.map { $0.textField?.stringValue } == Array(names.prefix(4)))
        #expect(after.allSatisfy { cell in before.contains { $0 === cell } })

        var event = try #require(rig.app.latest(FilesEvent.self, rig.workspace.id))
        event.paths?.append("ab9.txt")
        let listing = panel.listed(event)
        #expect(panel.outline.numberOfRows == 4)
        await listing?.value
        #expect(panel.outline.numberOfRows == 5)
    }
}
