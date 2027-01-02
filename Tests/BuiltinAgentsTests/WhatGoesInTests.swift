import AppKit
import Core
import Foundation
import ImageIO
import SwiftUI
import TestSupport
import Testing
import UniformTypeIdentifiers
import os

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// What a person drags or copies into a chat, as the program it comes from puts it on the pasteboard.
enum GivenFrom: String, CaseIterable, Sendable {
    case finder, finderSeveral, finderFolder, screenshot, tiffAlone, thumbnail, chromeDrag, chromeCopy, chromeLink
    case safariDrag, safariCopy, safariCopyOld, kelpsPicture, photos, notes, notesPicture, notesTwo, noteFolder
    case webWords, cells, words, link, pdf

    /// Puts it on `pb`, with files of its own in `folder`.
    @MainActor func fill(_ pb: NSPasteboard, in folder: URL) throws {
        func file(_ name: String, _ data: Data) throws -> NSPasteboardItem {
            let url = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            item.setString(name, forType: .string)   // as the Finder does
            return item
        }
        func item(_ data: [(NSPasteboard.PasteboardType, Data)]) -> NSPasteboardItem {
            let item = NSPasteboardItem()
            for (type, bytes) in data { item.setData(bytes, forType: type) }
            return item
        }
        let png = try picture(.png), tiff = try picture(.tiff), jpeg = try picture(.jpeg)
        let address = Data("https://shop.example/cat.jpg".utf8)
        let jpg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
        func rich(_ before: String, _ after: String, _ pictures: [Data]) throws -> Data {
            let words = NSMutableAttributedString(string: before)
            for picture in pictures {
                let held = NSTextAttachment()
                held.fileWrapper = FileWrapper(regularFileWithContents: picture)
                held.fileWrapper?.preferredFilename = "queue.png"
                words.append(NSAttributedString(attachment: held))
            }
            words.append(NSAttributedString(string: after))
            return try #require(words.rtfd(from: NSRange(location: 0, length: words.length)))
        }
        pb.clearContents()
        switch self {
        case .finder: pb.writeObjects([try file("shot.png", png)])
        case .finderSeveral: pb.writeObjects([try file("shot.png", png), try file("notes.csv", Data("a,b".utf8))])
        case .finderFolder:
            let url = folder.appendingPathComponent("Assets")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            pb.writeObjects([url as NSURL])
        case .screenshot: pb.writeObjects([item([(.png, png), (.tiff, tiff)])])
        case .tiffAlone: pb.writeObjects([item([(.tiff, tiff)])])
        case .thumbnail:
            pb.writeObjects([try file("TemporaryItems/NSIRD_screencaptureui_x1/Screenshot.png", png)])
        case .chromeDrag: pb.writeObjects([item([(jpg, jpeg), (.URL, address)])])
        case .chromeCopy: pb.writeObjects([item([(.png, png), (.html, Data("<img src='x'>".utf8))])])
        case .chromeLink: pb.writeObjects([item([(.URL, address)])])
        case .safariDrag: pb.writeObjects([item([(.string, address), (.URL, address), (jpg, jpeg), (.tiff, tiff)])])
        case .safariCopy: pb.writeObjects([item([(.tiff, tiff), (jpg, jpeg), (.html, Data("<img src='x'>".utf8))])])
        case .safariCopyOld: pb.writeObjects([item([(.tiff, tiff), (.URL, address), (.string, address)])])
        case .kelpsPicture: pb.writeObjects([item([(.png, png), (jpg, jpeg)])])
        case .photos:
            pb.writeObjects([NSFilePromiseProvider(fileType: UTType.heic.identifier, delegate: Promised.one)])
        case .notes:
            pb.writeObjects([
                item([(.rtfd, try rich("Before ", " after", [png])), (.string, Data("Before \u{FFFC} after".utf8))])
            ])
        case .notesPicture:
            pb.writeObjects([item([(.rtfd, try rich("", "", [png])), (.string, Data("\u{FFFC}".utf8))])])
        case .notesTwo:   // of one name
            let two = try rich("", "", [png, picture(.png, width: 60)])
            pb.writeObjects([item([(.rtfd, two), (.string, Data("\u{FFFC}\u{FFFC}".utf8))])])
        case .noteFolder:   // TextEdit takes one
            let held = NSTextAttachment()
            held.fileWrapper = FileWrapper(directoryWithFileWrappers: ["a.txt": .init(regularFileWithContents: png)])
            held.fileWrapper?.preferredFilename = "Assets"
            let words = NSAttributedString(attachment: held)
            let data = try #require(words.rtfd(from: NSRange(location: 0, length: words.length)))
            pb.writeObjects([item([(.rtfd, data), (.string, Data("\u{FFFC}".utf8))])])
        case .webWords:   // with the page's small pictures in it, which nobody means
            pb.writeObjects([
                item([(.rtfd, try rich("Before ", " after", [png])), (.string, Data("Before  after".utf8))])
            ])
        case .cells:
            pb.writeObjects([
                item([
                    (.string, Data("name\tsize\na.png\t40".utf8)), (.html, Data("<table></table>".utf8)), (.png, png),
                    (.tiff, tiff)
                ])
            ])
        case .words: pb.writeObjects(["Look at the queue" as NSString])
        case .link: pb.writeObjects([item([(.URL, address), (.string, address)])])
        case .pdf:
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
            pb.writeObjects([item([(.pdf, view.dataWithPDF(inside: view.bounds))])])
        }
    }
}

private final class Promised: NSObject, NSFilePromiseProviderDelegate {
    @MainActor static let one = Promised()
    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String { "IMG.HEIC" }
    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL) async throws {}
}

@MainActor private func picture(_ type: UTType, width: Int = 120) throws -> Data {
    let drawn = try #require(
        CGContext(
            data: nil, width: width, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    drawn.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.5, alpha: 1))
    drawn.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
    let out = NSMutableData()
    let to = try #require(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(to, try #require(drawn.makeImage()), nil)
    #expect(CGImageDestinationFinalize(to))
    return out as Data
}

/// What the field has after a drop and after a paste: a tile for each file or picture ("png 120×80"), and the words.
@MainActor
@Test(
    arguments: [
        (.finder, "png 120×80", "png 120×80"), (.finderSeveral, "png 120×80, csv", "png 120×80, csv"),
        (.finderFolder, "folder", "folder"), (.screenshot, "png 120×80", "png 120×80"),
        (.tiffAlone, "tiff 120×80", "tiff 120×80"), (.thumbnail, "png 120×80", "png 120×80"),
        (.chromeDrag, "jpeg 120×80", "jpeg 120×80"), (.chromeCopy, "png 120×80", "png 120×80"),
        (.chromeLink, "“https://shop.example/cat.jpg”", "nothing"),
        (.safariDrag, "jpeg 120×80", "jpeg 120×80"), (.safariCopy, "jpeg 120×80", "jpeg 120×80"),
        (.safariCopyOld, "tiff 120×80", "tiff 120×80"), (.kelpsPicture, "png 120×80", "png 120×80"),
        (.photos, "heic 120×80", "nothing"), (.notes, "png 120×80, “Before after”", "png 120×80, “Before after”"),
        (.notesPicture, "png 120×80", "png 120×80"), (.notesTwo, "png 120×80, png 60×80", "png 120×80, png 60×80"),
        (.noteFolder, "folder", "folder"),
        (.webWords, "“Before  after”", "“Before  after”"),
        (.cells, "“name\tsize\na.png\t40”", "“name\tsize\na.png\t40”"),
        (.words, "“Look at the queue”", "“Look at the queue”"),
        // Words, with no browser to read its page; with one it is a mention (`ChatWebPagesTests`).
        (.link, "“https://shop.example/cat.jpg”", "“https://shop.example/cat.jpg”"), (.pdf, "png 120×80", "png 120×80")
    ] as [(GivenFrom, String, String)])
func whatIsGivenGoesIn(from: GivenFrom, dropped: String, pasted: String) throws {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.tested), folder = tmp()
    app.extensions.reload()
    let session = Session(id: "gift", cwd: folder.path, command: "claude", agent: "claude", status: .idle)
    app.upsert(session)
    let pb = NSPasteboard.withUniqueName(), receive = PaneView.receive
    defer {
        pb.releaseGlobally()
        PaneView.receive = receive
    }
    PaneView.receive = { promised, folder, got in   // AppKit does it only in a real drag
        for _ in promised {
            let file = folder.appendingPathComponent("IMG_1.HEIC")
            got((try? picture(.heic).write(to: file)).map { file })
        }
    }

    func shown(_ give: (PaneView, ChatModel) -> String?) throws -> String {
        try from.fill(pb, in: folder)
        let pane = PaneView(session: session, app: app)
        pane.showChat(true)
        let model = try #require(pane.chat?.model)
        model.draft = ChatDraft()
        if let said = give(pane, model) { return said }
        if from == .thumbnail {   // macOS takes it away once it was dropped
            try FileManager.default.removeItem(at: folder.appendingPathComponent("TemporaryItems"))
        }
        let files = model.draft.files.map { path in
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return "gone" }
            if isFolder.boolValue { return "folder" }
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return (path as NSString).pathExtension }
            return "\(type.preferredFilenameExtension ?? "?") \(image.width)×\(image.height)"
        }
        let words = model.draft.text.isEmpty ? [] : ["“\(model.draft.text)”"]
        return files.isEmpty && words.isEmpty ? "nothing" : (files + words).joined(separator: ", ")
    }

    let drop = try shown { pane, _ in
        guard pb.availableType(from: pane.registeredDraggedTypes) != nil else { return "not offered" }
        return pane.take(pb) ? nil : "nothing"
    }
    #expect(drop == dropped, "dropped from \(from)")
    let paste = try shown { pane, model in
        if pane.pasteInChat(pb) { return nil }
        if let page = model.page(pasted: pb) { return page.word }
        model.draft.text = pb.words ?? ""   // as the field takes them
        return nil
    }
    #expect(paste == pasted, "pasted from \(from)")
}

/// A file out of another program's words is saved in a folder of its own, whatever its name says.
@MainActor
@Test(arguments: [("queue.png", "queue.png"), ("../../up.png", "up.png"), ("/etc/queue.png", "queue.png")])
func aFileOutOfWordsStaysInItsFolder(name: String, saved: String) throws {
    let files = try (0..<2).map { _ in try #require(Dropped.file(named: name)).standardizedFileURL }
    #expect(files.allSatisfy { $0.lastPathComponent == saved } && files[0] != files[1])
    #expect(files.allSatisfy { $0.deletingLastPathComponent().lastPathComponent.hasPrefix("kelp-") })
}

/// What is dropped or pasted goes into the message the keys are in: one being changed, or the one under the
/// conversation.
@MainActor
@Test func whatIsGivenGoesIntoTheMessageBeingChanged() async throws {
    let app = AppModel(), chat = Session(id: "s1", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude")
    app.sessions = [chat]
    let pane = PaneView(session: chat, app: app), pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    pane.showChat(true)
    let surface = try #require(pane.chat), model = surface.model
    let edit = ChatEdit(turn: "u", place: .start, draft: ChatDraft(text: "Fix it"), rest: nil)
    model.editing = edit
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 500, height: 200), styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let view = NSHostingView(rootView: ChatEditBox(model: model, edit: edit, main: surface.field))
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    #expect(try await waitFor { surface.field.changed?.hasKeys == true })
    let text = try #require(window.firstResponder as? NSTextView)
    let prompt = try #require(
        sequence(first: text as NSView, next: \.superview).lazy.compactMap { $0 as? StartPrompt }.first)

    func copy(_ file: String) {
        pb.clearContents()
        pb.writeObjects([URL(fileURLWithPath: file) as NSURL])
    }
    copy("/tmp/a.png")
    #expect(pane.take(pb))
    copy("/tmp/b.csv")
    #expect(prompt.onPaste?(pb) == true)
    pb.clearContents()
    pb.setString("now", forType: .string)
    #expect(pane.take(pb))
    #expect(model.editing?.draft == ChatDraft(text: "Fix it now", files: ["/tmp/a.png", "/tmp/b.csv"]))
    #expect(model.draft.isEmpty)

    window.makeFirstResponder(nil)
    copy("/tmp/c.png")
    #expect(pane.take(pb))
    #expect(model.draft.files == ["/tmp/c.png"] && model.editing?.draft.files.count == 2)
}

extension OneAtATime {
    /// ⌫ before the first letter takes the last file off, and a held one only words. ⌘Z brings the file back.
    @Test func backspaceTakesTheLastFileOff() throws {
        let model = ChatModel(id: "a", app: BareApp().app), all = ["/a.png", "/b.txt"]
        model.draft = ChatDraft(text: "Look", files: all)
        let window = field(model, ChatField.Handle()), was = Builtins.currentEvent
        shownWindows.append(window)
        defer { Builtins.currentEvent = was }
        let text = try #require(window.firstResponder as? NSTextView), undo = try #require(text.undoManager)
        func back(held: Bool = false) throws {
            let key = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: held, keyCode: 51))
            Builtins.currentEvent = { key }
            text.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        }
        try back()
        #expect(text.string == "Loo" && model.draft.files == all)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        try back(held: true)
        #expect(model.draft.files == all)
        undo.removeAllActions()
        try back()
        #expect(text.string == "Loo" && model.draft.files == ["/a.png"])
        undo.undo()
        #expect(model.draft.files == all)
    }

    /// ⌘Z brings back a file taken off with its ×, in its place, and ⇧⌘Z takes it off again.
    @Test func aFileTakenOffIsBroughtBack() throws {
        let model = ChatModel(id: "a", app: BareApp().app)
        model.draft = ChatDraft(text: "Look", files: ["/a.png", "/b.txt"])
        let window = field(model, ChatField.Handle()), view = try #require(window.contentView)
        shownWindows.append(window)
        let undo = try #require(window.firstResponder?.undoManager)
        view.layoutSubtreeIfNeeded()
        try #require(spoken(in: view).first { $0.spokenWords == "Remove a.png" }).spokenPress()
        #expect(model.draft.files == ["/b.txt"])
        undo.undo()
        #expect(model.draft.files == ["/a.png", "/b.txt"])
        undo.redo()
        #expect(model.draft.files == ["/b.txt"])
        model.draft.add(["/c.csv"])
        undo.undo()
        #expect(model.draft.files == ["/a.png", "/b.txt", "/c.csv"])
    }

    /// A file that is no longer there is said before the message goes, and the next ↩ sends it without that one. With
    /// nothing else in the message it stays.
    @Test func aFileThatIsGoneIsSaidBeforeTheMessageGoes() async throws {
        let model = ChatModel(id: "a", app: BareApp().app), handle = ChatField.Handle(), window = field(model, handle)
        shownWindows.append(window)
        let text = try #require(window.firstResponder as? NSTextView), here = tmp().path, gone = here + "/gone.txt"
        text.insertText("Look", replacementRange: NSRange(location: 0, length: 0))
        let draft = ChatDraft(text: "Look", files: [here, gone])
        model.draft = draft
        handle.send()
        #expect(try await waitFor { model.missing(model.draft)?.contains("gone.txt") == true })
        #expect(model.draft == draft && text.string == "Look")
        handle.send()
        // There is no daemon to take it, so what was sent is in the field again.
        #expect(try await waitFor { model.draft == ChatDraft(text: "Look", files: [here]) && text.string == "Look" })
        #expect(model.missing(draft) == nil)

        let alone = ChatDraft(files: [gone])
        for _ in 0..<2 {
            #expect(await model.withoutGone(alone) == nil && model.missing(alone) == "Can’t find gone.txt.")
        }
        model.gone = []
        model.editing = ChatEdit(turn: "u", place: .start, draft: draft, rest: nil)
        // Once it counts as sent the field below has the keys, and the next ↩ with them.
        let sent = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = model.editing
        } onChange: {
            sent.withLock { $0 = true }
        }
        await model.sendEdited()
        #expect(model.missing(draft) != nil && !sent.withLock { $0 })
    }

    /// A photo comes from Photos long after it was dropped: it goes in the message, is told only then, and who types
    /// elsewhere meanwhile types on there.
    @Test func aPhotoThatComesLateLeavesTheKeys() async throws {
        let app = BareApp().app, folder = tmp(), pb = NSPasteboard.withUniqueName(), receive = PaneView.receive
        let chat = Session(id: "s1", cwd: folder.path, command: "claude", agent: "claude", status: .idle)
        app.upsert(chat)
        var come: (@MainActor (URL?) -> Void)?, told: [Bool] = []
        PaneView.receive = { come = $2 }
        defer {
            PaneView.receive = receive
            pb.releaseGlobally()
        }
        let pane = PaneView(session: chat, app: app), other = NSTextView(), both = NSStackView(views: [pane, other])
        pane.showChat(true)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        both.distribution = .fillEqually
        window.contentView = both
        shownWindows.append(window)
        both.layoutSubtreeIfNeeded()
        let surface = try #require(pane.chat)
        #expect(try await waitFor { surface.field.prompt?.window != nil })
        window.makeFirstResponder(other)
        try GivenFrom.photos.fill(pb, in: folder)
        let isTaken = pane.take(pb, told: { told.append($0) })
        #expect(isTaken && told.isEmpty)
        #expect(surface.field.hasKeys)   // the drop itself takes them, as any does
        window.makeFirstResponder(other)
        let photo = try #require(come)
        photo(folder.appendingPathComponent("IMG_1.HEIC"))
        #expect(surface.model.draft.files.map { ($0 as NSString).lastPathComponent } == ["IMG_1.HEIC"])
        #expect(window.firstResponder === other && told == [true])
        photo(nil)
        #expect(told == [true, false])
    }
}
