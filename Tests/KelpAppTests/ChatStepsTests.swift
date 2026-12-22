import AppKit
import Core
import SwiftUI
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import KelpApp
@testable import KelpKit

// What a run of tools leads to in the chat view: the pictures the agent looked at, and the artifact pages it used.

@Test func aRunsPicturesAreCountedStepByStep() {
    let steps: [SessionConversation.Step] = [
        .init(tool: "Read", detail: "a.png", id: "a", pictures: 2), .init(tool: "Bash", detail: "ls", id: "b"),
        .init(tool: "Read", detail: "c.png", id: "c", pictures: 1), .init(tool: "Read", detail: "d", pictures: 1)
    ]
    #expect(
        ChatPicture.all(steps) == [
            .init(step: "a", index: 0), .init(step: "a", index: 1), .init(step: "c", index: 0)
        ])   // a step with no id can't be asked for
    #expect(ChatPicture.all(nil).isEmpty)
}

@Test func aStepSaysItsToolAndFileShortly() {
    #expect(ChatSteps.name("mcp__claude-artifacts__read_artifact") == "claude-artifacts: read_artifact")
    #expect(ChatSteps.name("Bash") == "Bash")
    #expect(ChatSteps.detail("/p/Sources/a.swift", in: "/p") == "Sources/a.swift")
    #expect(ChatSteps.detail("/q/a.swift", in: "/p") == "/q/a.swift" && ChatSteps.detail("ls /p", in: "/p") == "ls /p")
}

/// Quick Look tells what to show by a file's name, so a picture is written with the ending of what it is.
@Test func aPictureOpensAsAFileOfItsKind() async throws {
    let pixel = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let chat = UUID().uuidString, step = ChatPicture(step: "2026-12-22T10:00:00.000Z/../x", index: 1)
    for (kind, ending) in [(NSBitmapImageRep.FileType.png, "png"), (.jpeg, "jpeg")] {
        let data = try #require(pixel.representation(using: kind, properties: [:]))
        let file = try #require(await ChatModel.write(data, step, chat: chat))
        #expect(file.lastPathComponent == "20261222T100000000Zx-2." + ending)
        #expect(try Data(contentsOf: file) == data)
        try FileManager.default.removeItem(at: file)
    }
    #expect(await ChatModel.write(Data("no picture".utf8), step, chat: chat) == nil)
}

/// A page on this Mac is a file too, and shows once: as the page.
@Test func aPageIsntListedAsAFileAsWell() {
    var turn = SessionConversation.Turn(id: "d", role: .did, text: "Edited 2 files")
    turn.files = [.init(path: "/p/doc.md", added: 1, removed: 0), .init(path: "a.swift", added: 1, removed: 0)]
    let page = ArtifactItem(slug: "doc", type: "doc", title: "Doc", created: 0, target: "/p/doc.md")
    turn.pages = [.init(item: page, doing: .editing)]
    let path = { (file: String) in file.hasPrefix("/") ? file : "/p/" + file }
    #expect(ChatPages.files(of: turn, path: path).map(\.path) == ["a.swift"])
    turn.pages = nil
    #expect(ChatPages.files(of: turn, path: path).count == 2)
}

@Test(
    arguments: [
        (.editing, true, "Editing now"), (.editing, false, "Edited"), (.reading, true, "Reading now"),
        (.reading, false, "Read"), (.answering, false, "Answered comments")
    ] as [(SessionPage.Doing, Bool, String)])
@MainActor func aPagesRowSaysWhatIsDoneThere(doing: SessionPage.Doing, now: Bool, words: String) {
    #expect(ChatPageRow.words(doing, now: now) == words)
}

extension OneAtATime {
    /// Only the page the agent is on while it works reads as in use now.
    @Test func aPageIsInUseOnlyWhileItsAgentWorks() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var session = Session(
            id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .working)
        session.page = SessionPage(target: "/p/doc.md", doing: .editing, at: Date())
        app.sessions = [session]
        #expect(model.pageNow == "/p/doc.md")
        app.sessions[0].status = .done
        #expect(model.pageNow == nil)
    }

    /// Files offers what a page's row does to the other built-ins, with the panel's own menu.
    @Test func aPagesRowHasThePanelsMenu() throws {
        let app = BareApp().app
        let here = ArtifactItem(slug: "doc", type: "doc", title: "Doc", created: 0, target: "/p/doc.md")
        var web = ArtifactItem(
            slug: "web", type: "page", title: "Web", created: 0, url: "https://claude.ai/artifact/a",
            target: "https://claude.ai/artifact/a")
        web.copy = .full
        let pages = ArtifactActions.listed(app)
        #expect(pages.menu(here, "w").items.first?.title == "Open")
        #expect(pages.menu(web, "w").items.prefix(2).map(\.title) == ["Open in Browser", "Open Copy on This Mac"])
    }
}
