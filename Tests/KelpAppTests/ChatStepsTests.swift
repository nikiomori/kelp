import AppKit
import Core
import SwiftUI
import Testing
import WorkbenchKit

@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import KelpApp
@testable import KelpKit

// What a run of tools leads to in the chat view: the pictures the agent looked at, and the artifact pages it used.

@MainActor @Test func aRunsPicturesAreCountedStepByStep() {
    let steps: [SessionConversation.Step] = [
        .init(tool: "Read", detail: "a.png", id: "a", pictures: 2), .init(tool: "Bash", detail: "ls", id: "b"),
        .init(tool: "Read", detail: "c.png", id: "c", pictures: 1), .init(tool: "Read", detail: "d", pictures: 1)
    ]
    #expect(
        ChatPicture.all(steps) == [
            .init(step: "a", index: 0, name: "a"), .init(step: "a", index: 1, name: "a"),
            .init(step: "c", index: 0, name: "c")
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
        #expect(file.lastPathComponent == "Picture." + ending)
        #expect(file.deletingLastPathComponent().lastPathComponent == "20261222T100000000Zx-2")
        let named = ChatPicture(step: "b", index: 0, name: "shot")
        #expect(await ChatModel.write(data, named, chat: chat)?.lastPathComponent == "shot." + ending)
        #expect(try Data(contentsOf: file) == data)
        try FileManager.default.removeItem(at: file)
    }
    #expect(await ChatModel.write(Data("no picture".utf8), step, chat: chat) == nil)
}

/// A picture is drawn whole: 160 points high among others, up to 320 alone, never larger than it is.
@Test(arguments: [
    (1257, 480, false, 419, 160), (222, 480, false, 74, 160), (1200, 600, true, 640, 320), (32, 20, false, 32, 20),
    (100, 300, true, 100, 300)
])
func aPictureIsDrawnWhole(width: Int, height: Int, alone: Bool, drawnWidth: Int, drawnHeight: Int) {
    let size = ChatPicture.size(CGSize(width: width, height: height), alone: alone)
    #expect(size == CGSize(width: drawnWidth, height: drawnHeight))
}

/// Pictures go on in the next row, under the tallest of the row before.
@Test func picturesGoOnInTheNextRow() {
    let sizes = [(74, 160), (240, 160), (419, 160), (32, 20)].map { CGSize(width: $0.0, height: $0.1) }
    #expect(
        PictureRows.frames(sizes, in: 440).map(\.origin) == [
            CGPoint(x: 0, y: 0), CGPoint(x: 82, y: 0), CGPoint(x: 0, y: 168), CGPoint(x: 0, y: 336)
        ])
    #expect(PictureRows.frames(sizes, in: 460).last?.origin == CGPoint(x: 427, y: 168))
}

/// What is kept of a picture has two pixels a point, says the size of the whole, and stands as its camera was held.
@Test(arguments: [(1, 1200, 600), (6, 600, 1200)])
func aPicturesCopyIsSmallAndUpright(orientation: Int, width: Int, height: Int) throws {
    let context = try #require(
        CGContext(
            data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let data = NSMutableData(), image = try #require(context.makeImage())
    let file = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(file, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    #expect(CGImageDestinationFinalize(file))
    let small = try #require(ChatModel.small(data as Data, alone: false))
    #expect(small.size == CGSize(width: width, height: height))
    #expect(small.cgImage(forProposedRect: nil, context: nil, hints: nil)?.height == 320)
    #expect(ChatModel.small(Data("no picture".utf8), alone: false) == nil)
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

/// One wider than the column is as wide as it and no taller than that makes it.
@MainActor @Test(arguments: [(400, 200, 100), (200, 200, 100), (1000, 200, 100), (300, 400, 150)])
func aWidePictureLeavesNoRoomAroundIt(wide: Double, high: Double, column: Double) {
    _ = NSApplication.shared
    let image = NSImage(size: NSSize(width: wide, height: high), flipped: false) { _ in true }
    let host = NSHostingView(
        rootView: PictureRows { PictureFace(image: image, shows: "", alone: true, open: {}) { nil } }
            .frame(width: column))
    #expect(abs(host.fittingSize.height - column * high / wide) < 1)
}
