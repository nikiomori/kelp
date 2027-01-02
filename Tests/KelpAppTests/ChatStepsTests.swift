import AppKit
import Core
import SwiftUI
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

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

/// A message shows its pictures and its words: not the marks its agent put for pictures it has on record, nor a path of
/// one. What it has no record of are the files the message begins with.
@Test(arguments: [
    ("[Image #1] [Image #2] Look", 2, [], "Look"), ("[Image 1]  Look", 1, [], "Look"),
    ("[image: a b.png] Look", 1, [], "Look"), ("  Look", 1, [], "Look"), ("[Image #1]", 1, [], ""),
    ("Look at [Image #1]", 1, [], "Look at [Image #1]"), ("[Image #1] Look", 0, [], "[Image #1] Look"),
    ("[Image #1]  /tmp/kelp-1/a.png Look", 1, [], "Look"),
    ("/tmp/kelp-1/a.png Look", 0, ["/tmp/kelp-1/a.png"], "Look"),
    ("/logo.png is missing", 0, [], "/logo.png is missing"), (tooMany.sent, 10, tooMany.files, "Look")
])
func aMessageShowsItsPicturesAndWords(sent: String, recorded: Int, files: [String], words: String) {
    let known = (0..<recorded).map { ChatPicture(step: "s", index: $0) }, split = ChatPicture.split(sent, known)
    #expect(split.pictures.compactMap(\.file) == files)
    #expect(split.pictures.filter { $0.file == nil } == (files.isEmpty ? known : []))
    #expect(split.words == words)
}

/// Twelve pictures sent to Grok, which took ten: it has marks for these, and the paths of all.
private let tooMany: (sent: String, files: [String]) = {
    let files = (1...12).map { "/tmp/kelp-1/\($0).png" }
    return ((1...10).map { "[Image #\($0)] " }.joined() + " " + files.joined(separator: " ") + " Look", files)
}()

/// A picture sent stays drawn once its agent has it on record. Another message isn't shown with it.
@MainActor @Test(arguments: [("[Image #1] Look", true), ("[Image #1] And this?", false)])
func aPictureSentStaysDrawn(recorded: String, isIt: Bool) throws {
    let model = ChatModel(id: "a", app: BareApp().app), sent = "/tmp/kelp-1/a.png Look", image = NSImage()
    model.show(.init(turns: [], more: false, known: true))
    model.sending = [sent]
    model.thumbnails[try #require(ChatPicture.split(sent).pictures.first)] = (image, true)
    var turn = SessionConversation.Turn(id: "u", role: .user, text: recorded)
    turn.steps = [.init(tool: "", detail: "", id: "u", pictures: 1)]
    model.show(.init(turns: [turn], more: false, known: true))
    #expect((model.thumbnails[ChatPicture(step: "u", index: 0)]?.image === image) == isIt && model.sending.isEmpty)
}

/// A message shows once: on its way until its agent has it, which may have it in other words. One the agent never heard
/// stays on its way, and the next ones don't show twice for it.
@MainActor
@Test(
    arguments: [
        (["Go on"], ["Go on"], []), (["?", "Go on"], ["Go on"], ["?"]), (["First", "Then"], ["1. First"], ["Then"]),
        (["Again", "Again"], ["Again"], ["Again"]), (["First", "Then"], ["First", "Then"], []),
        ([], ["Typed there"], [])
    ] as [([String], [String], [String])])
func aMessageShowsOnce(sent: [String], heard: [String], onTheirWay: [String]) {
    let model = ChatModel(id: "a", app: BareApp().app)
    model.show(.init(turns: [], more: false, known: true))
    model.sending = sent
    let turns = heard.enumerated().map { SessionConversation.Turn(id: "\($0)", role: .user, text: $1) }
    model.show(.init(turns: turns, more: false, known: true))
    #expect(model.sending == onTheirWay)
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
        #expect(pages.menu(web, "w").items.prefix(2).map(\.title) == ["Open", "Open in Browser"])
    }
}

/// One wider than the column is as wide as it and no taller than that makes it, also where a short chat has room.
@MainActor @Test(arguments: [(400, 200, 100), (200, 200, 100), (1000, 200, 100), (300, 400, 150)])
func aWidePictureLeavesNoRoomAroundIt(wide: Double, high: Double, column: Double) {
    _ = NSApplication.shared
    let image = NSImage(size: NSSize(width: wide, height: high), flipped: false) { _ in true }
    let face = PictureFace(image: image, shows: "", alone: true, open: {}) { nil }
    let rows = NSHostingView(rootView: PictureRows { face }.frame(width: column)).fittingSize.height
    let inAnswer = NSHostingController(rootView: face).sizeThatFits(in: CGSize(width: column, height: 600)).height
    #expect([rows, inAnswer].allSatisfy { abs($0 - column * high / wide) < 1 })
}
