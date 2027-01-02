import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// A prompt handed over by an agent: closing puts the text back and says so beside the file; Cancel only says so.
extension AppOfItsOwn {
    private func opened(_ rig: AppRig, text: String) async throws -> (PromptTab, String) {
        let path = rig.root.path + "/prompt with space.md"
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let tab = PromptTab(uri: TabURI.prompt(path), app: rig.app)
        return (tab, path)
    }

    @Test func aPromptsURIKeepsItsPath() {
        #expect(TabURI.promptPath(TabURI.prompt("/tmp/a b/c.md")) == "/tmp/a b/c.md")
    }

    @Test func closingAPromptWritesItsTextAndSaysItsDone() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let (tab, path) = try await opened(rig, text: "draft")
        #expect(try await waitFor { tab.typed != nil })
        tab.type("long prompt\n")
        #expect(await tab.close())
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "long prompt\n")
        #expect(FileManager.default.fileExists(atPath: path + TabURI.promptDone))
    }

    /// Saved meanwhile in another tab: closing keeps that and stays open; closing again puts this text there.
    @Test func closingAPromptChangedElsewhereAsksFirst() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let (tab, path) = try await opened(rig, text: "draft")
        #expect(try await waitFor { tab.typed != nil })
        try "saved elsewhere\n".write(toFile: path, atomically: true, encoding: .utf8)
        tab.type("mine\n")
        #expect(await tab.close() == false)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "saved elsewhere\n")
        #expect(!FileManager.default.fileExists(atPath: path + TabURI.promptDone))
        #expect(await tab.close())
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "mine\n")
    }
}

extension AppOfItsOwn {
    /// A server's change: the tab's own file in its buffer, for its undo; another file written; one with unsaved edits holds it all.
    @Test func aServersChangeReachesTheBufferAndOtherFiles() async throws {
        let rig = try await AppRig(files: ["a.txt": "old\n", "b.txt": "old\n"])
        defer { rig.done() }
        rig.app.worktrees = [rig.workspace]
        let a = rig.workspace.path + "/a.txt", b = rig.workspace.path + "/b.txt"
        let tab = FileTab(uri: TabURI.file(a), app: rig.app)
        await tab.loading?.value
        let edit = [CodeEdit(line: 0, column: 0, endLine: 0, endColumn: 3, text: "new")]
        await tab.server.apply([CodeFileEdit(path: a, edits: edit), CodeFileEdit(path: b, edits: edit)])
        #expect(tab.editor?.text == "new\n")
        #expect(try String(contentsOfFile: b, encoding: .utf8) == "new\n")
        #expect(try String(contentsOfFile: a, encoding: .utf8) == "old\n")   // unsaved, as a typed change is
    }
}
