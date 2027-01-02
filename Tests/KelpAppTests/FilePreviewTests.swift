import AppKit
import Core
import DesignKit
import Foundation
import ImageIO
import PDFKit
import TestSupport
import Testing
import UniformTypeIdentifiers
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// What the Mac can show is shown, and what may be text is tried as text first: a private key isn't a Keynote, a
/// TypeScript file no film.
@Test func aFilesEndingSaysHowItIsShown() {
    let rows: [(FilePreviews.Kind?, [String])] = [
        (
            .always,
            [
                "a.png", "SCAN.TIF", "a.heif", "a.avif", "a.psd", "a.icns", "a.svg", "a.pdf", "a.rtf", "a.docx",
                "a.odt",
                "a.m4a", "a.flac", "a.m4v", "a.ttf", "a.otf"
            ]
        ),
        (
            .unlessText,
            [
                "server.key", "main.ts", "messages.pot", "graph.dot", "report.xls", "letter.doc", "cube.stl",
                "photo.nef", "a.jp2"
            ]
        ),
        (
            nil,
            [
                "a.swift", "a.html", "a.json", "a.xml", "a.plist", "a.csv", "a.tsv", "a.md", "a.m3u8", "Makefile",
                "disk.raw", "disk.img", "a.zip", "a.bin", "a.sqlite", "a.mid"
            ]
        )
    ]
    for (kind, names) in rows { for name in names { #expect(FilePreviews.kind(name) == kind, "\(name)") } }
}

/// `wide` × `high` pixels as a file of `type`, `count` of them, with a camera's `turn`.
private func pictureFile(_ type: UTType, wide: Int = 40, high: Int = 20, count: Int = 1, turn: Int = 1) throws -> Data {
    let context = try #require(
        CGContext(
            data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(context.makeImage()), data = NSMutableData()
    let file = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, count, nil))
    for _ in 0..<count {
        CGImageDestinationAddImage(file, image, [kCGImagePropertyOrientation: turn] as CFDictionary)
    }
    #expect(CGImageDestinationFinalize(file))
    return data as Data
}

private func document(pages: Int) throws -> Data {
    let doc = PDFDocument()
    for index in 0..<pages { doc.insert(PDFPage(), at: index) }
    return try #require(doc.dataRepresentation())
}

/// A picture is as big as its pixels, a photo stands as its camera held it, and a GIF keeps its frames.
@MainActor @Test func aPictureIsReadAsItIs() throws {
    let folder = tmp()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let rows: [(String, Data, NSSize)] = [
        ("a.png", try pictureFile(.png), NSSize(width: 40, height: 20)),
        ("turned.jpg", try pictureFile(.jpeg, turn: 6), NSSize(width: 20, height: 40)),
        ("moving.gif", try pictureFile(.gif, count: 3), NSSize(width: 40, height: 20)),
        (
            "a.svg", Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="30" height="10"/>"#.utf8),
            NSSize(width: 30, height: 10)
        )
    ]
    for (name, data, size) in rows {
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        let (image, bytes) = try #require(Preview.picture(at: file.path), "\(name)")
        #expect(bytes == data)
        #expect(ImagePreview(image: image, url: file, bytes: bytes).image?.size == size, "\(name)")
        let frames = (image.representations.first as? NSBitmapImageRep)?.value(forProperty: .frameCount) as? Int
        #expect(name != "moving.gif" || frames == 3)
    }
    let damaged = folder.appendingPathComponent("damaged.png")
    try Data([0x89, 0, 1]).write(to: damaged)
    #expect(Preview.picture(at: damaged.path) == nil)
}

/// The terminal's card on a damaged picture says what the file is: it was an empty card.
@MainActor @Test func aDamagedPicturesCardSaysWhatItIs() async throws {
    let file = tmp().appendingPathExtension("png")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data([0x89, 0, 1]).write(to: file)
    let model = PreviewModel(path: file.path, line: nil, cwd: "/", app: AppModel(builtins: Builtins.tested))
    await model.load(worktree: nil)
    #expect(model.image == nil && model.lines.map(\.text) == ["Binary file"])
}

/// The last version's picture stays over a PDF made again until its new pages are drawn, as PDFKit shows none for a
/// moment and the tab blinked at every save. The keys a click gave the pages stay in the view.
@MainActor @Test func aPDFMadeAgainDoesntBlink() throws {
    _ = NSApplication.shared
    let pdf = LinkedPDFView(app: AppModel(builtins: []))
    let first = try document(pages: 2), second = try document(pages: 3)
    pdf.document = PDFDocument(data: first)
    let next = try #require(PDFDocument(data: second))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
    PreviewWindows.kept.append(window)
    window.contentView = pdf
    window.orderFront(nil)
    let stand = NSBitmapImageRep(data: try pictureFile(.png))?.cgImage
    NSView.takePicture = { _, _ in stand }
    Motion.pinned = false
    defer {
        NSView.takePicture = { $0.serverPicture(of: $1) }
        Motion.pinned = nil
        window.orderOut(nil)
    }
    #expect(window.makeFirstResponder(pdf.documentView))
    pdf.showAgain(next, bytes: second)
    #expect(pdf.layer?.sublayers?.contains { $0.name == NSView.leaving } == true)
    #expect(window.firstResponder === pdf && pdf.document === next)
}

extension AppOfItsOwn {
    private func opened(_ name: String, _ data: Data, in rig: AppRig) async throws -> FileTab {
        let path = rig.workspace.path + "/" + name
        try data.write(to: URL(fileURLWithPath: path))
        let tab = FileTab(uri: TabURI.file(path), app: rig.app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentView = tab.view
        PreviewWindows.kept.append(window)
        await tab.loading?.value
        return tab
    }

    /// An ending two kinds of file have goes by what is in the file: a key's text opens to edit, a picture shows.
    @Test func aFileThatMayBeTextIsReadFirst() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let key = try await opened("server.key", Data("-----BEGIN PRIVATE KEY-----\n".utf8), in: rig)
        #expect(key.editor?.text == "-----BEGIN PRIVATE KEY-----\n" && key.following == nil)
        let picture = try await opened("a.tga", try pictureFile(.png), in: rig)
        #expect(picture.editor == nil)
        #expect(try await waitFor { picture.following?.shown is PicturePreview })
    }

    /// A file focused while it is still read has the keys once it shows, so ⌘C and the arrows work at once. Who types
    /// elsewhere by then keeps them.
    @Test(arguments: [false, true]) func aPreviewTakesTheKeysOnceItShows(elsewhere: Bool) async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("a.pdf", try document(pages: 1), in: rig), field = NSTextView()
        tab.view.addSubview(field)
        tab.focus()
        if elsewhere { tab.view.window?.makeFirstResponder(field) }
        #expect(try await waitFor { tab.following?.shown is LinkedPDFView })
        let shown = try #require(tab.following?.shown)
        #expect(shown.window != nil && shown.window?.firstResponder === (elsewhere ? field : shown))
    }

    /// A PDF made again from its source stays on its page, at its place and zoom; one half written changes nothing.
    @Test func aPDFMadeAgainKeepsItsPlace() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let tab = try await opened("paper.pdf", try document(pages: 6), in: rig)
        #expect(try await waitFor { tab.following?.shown is LinkedPDFView })
        let pdf = try #require(tab.following?.shown as? LinkedPDFView), first = try #require(pdf.document)
        tab.view.layoutSubtreeIfNeeded()
        pdf.scaleFactor = 1.5
        pdf.layoutDocumentView()
        pdf.go(to: try #require(first.page(at: 3)))
        let at = try #require(pdf.documentView?.visibleRect.origin)
        #expect(at.y > 0)

        tab.following?.show(NSView())   // what couldn't be read
        #expect(tab.following?.shown === pdf && pdf.document === first)

        #expect(try await waitFor { rig.app.latest(FileEvent.self, tab.path)?.stamp != nil })
        try document(pages: 8).write(to: tab.url, options: .atomic)
        #expect(try await waitFor { pdf.document?.pageCount == 8 })
        let now = try #require(pdf.documentView?.visibleRect.origin)
        #expect(tab.following?.shown === pdf && pdf.scaleFactor == 1.5)
        #expect(pdf.currentPage.flatMap { pdf.document?.index(for: $0) } == 3)
        #expect(abs(now.y - at.y) < 1, "\(now) after \(at)")
    }
}

/// Windows the tabs sit in for a test, never shown: kept, as a view only holds its window weakly.
@MainActor private enum PreviewWindows { static var kept: [NSWindow] = [] }
