import AppKit
import Core
import PDFKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// A PDF of one page, `size` points large.
private func pdf(_ size: CGSize = CGSize(width: 300, height: 400)) throws -> Data {
    let page = PDFPage(), document = PDFDocument()
    page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
    document.insert(page, at: 0)
    return try #require(document.dataRepresentation())
}

/// A document's first page is drawn as it stands, once, and again after the file was written again. What macOS has no
/// picture of has none: its icon isn't taken for one.
@MainActor @Test func aDocumentsFirstPageIsDrawnOnce() async throws {
    let folder = tmp(), file = folder.appendingPathComponent("report.pdf"), box = CGSize(width: 60, height: 60)
    try pdf().write(to: file)
    let page = try #require(await FirstPage.picture(of: file.path, in: box))
    #expect(page.size.height > page.size.width)
    #expect(await FirstPage.picture(of: file.path, in: box) === page)

    try pdf(CGSize(width: 400, height: 300)).write(to: file)
    try FileManager.default.setAttributes([.modificationDate: Date() + 60], ofItemAtPath: file.path)
    let next = try #require(await FirstPage.picture(of: file.path, in: box))
    #expect(next.size.width > next.size.height)

    let data = folder.appendingPathComponent("facts.nobodyknows")
    try Data([0, 1, 2]).write(to: data)
    #expect(await FirstPage.picture(of: data.path, in: box) == nil)
    #expect(await FirstPage.picture(of: folder.path + "/gone.pdf", in: box) == nil)

    // A tile or card that has gone asks for nothing more.
    let asked = Task { await FirstPage.picture(of: file.path, in: box) }
    asked.cancel()
    #expect(await asked.value == nil)
}

/// The card on a path shows a document's first page. A text with a document's ending is still text, and a file that
/// has no page says what it is.
@MainActor @Test func aPathsCardShowsADocumentsFirstPage() async throws {
    let folder = tmp(), app = AppModel(builtins: Builtins.tested)
    let rows: [(name: String, bytes: Data, hasPage: Bool, lines: [String])] = [
        ("report.pdf", try pdf(), true, []),
        ("main.ts", Data("let a = 1".utf8), false, ["let a = 1"]),
        ("facts.sqlite", Data([0, 1, 2]), false, ["Binary file"])
    ]
    for row in rows {
        let file = folder.appendingPathComponent(row.name)
        try row.bytes.write(to: file)
        let model = PreviewModel(path: file.path, line: nil, cwd: "/", app: app)
        await model.load(worktree: nil)
        #expect((model.image != nil) == row.hasPage, "\(row.name)")
        #expect(model.lines.map(\.text) == row.lines, "\(row.name)")
    }
}

/// The documents a sent message begins with stand over its words, as each agent is told of them. Any other path stays
/// in the words: a text file's, one the words are about. A file moved since is still what was sent.
@Test func aSentMessagesDocumentsAreToldFromItsWords() {
    let folder = "/tmp/sent", report = folder + "/report.pdf", plan = folder + "/my plan.docx"
    let notes = folder + "/notes.md", gone = folder + "/gone.pdf"
    let rows: [(text: String, files: [String], documents: [String])] = [
        ("Sum up", [report], [report]), ("Compare\nthem", [plan, report], [plan, report]), ("", [report], [report]),
        ("Read", [notes, report], [report]), ("Read", [notes], []), ("Find it", [gone], [gone]), ("Go on", [], []),
        ("/review", [report], [report]), ("Look at \(report)", [], [])
    ]
    for row in rows {
        for agent in ["claude", "codex"] {
            let sent = ChatDraft(text: row.text, files: row.files).message(to: agent)
            let shown = ChatDraft.documents(in: sent)
            #expect(shown.files == row.documents, "\(sent)")
            let rest = ChatDraft(text: row.text, files: row.files.filter { !row.documents.contains($0) })
            #expect(shown.words.trimmingCharacters(in: .whitespaces) == rest.message(to: agent), "\(sent)")
        }
    }
}

/// The page takes the icon's place on a tile, which keeps its size as the page comes.
@MainActor @Test func aTileKeepsItsSizeAsThePageComes() async throws {
    let file = tmp().appendingPathComponent("report.pdf")
    try pdf().write(to: file)
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let view = NSHostingView(rootView: ChatFileTile(path: file.path, row: [], model: ChatModel(id: "s", app: app)) {})
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = view
    func drawn() -> Data? {
        view.layoutSubtreeIfNeeded()
        guard let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture.tiffRepresentation
    }
    let bare = drawn(), size = view.fittingSize
    #expect(try await waitFor { drawn() != bare })
    #expect(view.fittingSize == size && size.width > 0)
}
