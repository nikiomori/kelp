import AppKit
import Core
import DesignKit
import Foundation
import PDFKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

extension AppOfItsOwn {
    /// An agent is given the words selected in a PDF and the page they are on, or the file alone. The PDF's own menu
    /// sends them too, except inside another page.
    @Test func thePDFsWordsGoToTheAgentWithTheirPage() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        rig.app.extensions.reload()
        let path = rig.repo + "/api.pdf"
        try FramedPreviews.pdf([["Alpha beta", "gamma"], ["delta"]]).write(to: URL(fileURLWithPath: path))
        func opened(inPage: Bool) async throws -> (FileTab, LinkedPDFView) {
            let tab = FileTab(uri: TabURI.file(path), app: rig.app, inPage: inPage)
            FramedPreviews.show(tab.view)
            #expect(try await waitFor { tab.following?.shown is LinkedPDFView })
            return (tab, try #require(tab.following?.shown as? LinkedPDFView))
        }
        let (tab, pdf) = try await opened(inPage: false), document = try #require(pdf.document)
        #expect(tab.quoteInPDF.isEmpty)
        let first = try #require(document.page(at: 0)), second = try #require(document.page(at: 1))
        let word = ((second.string ?? "") as NSString).range(of: "delta")
        let start = ((first.string ?? "") as NSString).range(of: "beta")
        for (selection, quote) in [
            (second.selection(for: word), ", page 2:\n> delta\n"),
            (
                document.selection(
                    from: first, atCharacterIndex: start.location, to: second, atCharacterIndex: NSMaxRange(word) - 1),
                ", pages 1-2:\n> beta\n> gamma\n> delta\n"
            )
        ] {
            pdf.setCurrentSelection(try #require(selection), animate: false)
            #expect(tab.quoteInPDF == quote)
        }
        #expect(tab.sendSelectionToAgent())

        let click = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                windowNumber: pdf.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        var sent = 0
        pdf.onSend = { sent += 1 }
        let item = try #require(pdf.menu(for: click)?.items.last)
        #expect(item.title == "Send to Agent" && item.keyEquivalent == "\r")
        MenuCard.send(item)
        #expect(sent == 1)
        let (_, inPage) = try await opened(inPage: true)
        #expect(inPage.menu(for: click)?.items.contains { $0.title == "Send to Agent" } != true)
    }
}
