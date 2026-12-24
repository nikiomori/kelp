import AppKit
import Core
import Markdown
import WebKit

/// A document leaves as people pass documents on: a PDF in A4 pages as it prints, its Markdown as it is, or a Word file
/// (the system's own writer: headings, lists, tables and links keep their look; code is plain text).
extension MarkdownTab {
    /// Prints the page as the preview shows it, through the system's print panel (which can also save a PDF).
    func printPage() {
        guard let window = view.window else { return }
        if web.isHidden { selectMode(2) }
        let op = web.printOperation(with: NSPrintInfo.shared)
        op.view?.frame = web.bounds
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// The page as the preview shows it, in A4 pages, saved at `to` without a panel.
    func exportDocumentPDF(_ to: URL) async throws {
        guard let window = view.window else { throw CocoaError(.fileWriteUnknown) }
        if web.isHidden { selectMode(2) }   // the page as the preview shows it, not the Markdown
        try await pageShown()
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = to
        let op = web.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = web.bounds
        let done = PrintDone()
        op.runModal(
            for: window, delegate: done, didRun: #selector(PrintDone.printOperationDidRun(_:success:contextInfo:)),
            contextInfo: nil)
        guard await done.wait() else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Waits for the preview to show the document whole. Printed with no page in it, a web view never says it's done;
    /// with a page still loading, it leaves as the one sheet drawn so far. A picture that never comes is WebKit's to
    /// give up on, which ends the loading too.
    private func pageShown() async throws {
        var render: Task<Void, Never>?
        repeat {   // what is typed meanwhile starts another
            render = renderTask
            await render?.value
        } while render != renderTask
        guard Self.loaded.object(forKey: self) != nil else { throw CocoaError(.fileReadUnknown) }
        let shown = WaitOnce()
        let watch = web.observe(\.isLoading, options: .initial) { web, _ in
            MainActor.assumeIsolated { if !web.isLoading { shown.finish(true) } }   // WebKit sets it on the main thread
        }
        defer { watch.invalidate() }
        await shown.wait()
    }

    /// The document's Markdown, as the file holds it.
    func exportMarkdown(_ to: URL) throws {
        try editor.text.write(to: to, atomically: true, encoding: .utf8)
    }

    /// The document as a Word file, from the page the Markdown makes (light, whatever the window's look).
    func exportWord(_ to: URL) throws {
        try Self.word(editor.text, baseURL: url.deletingLastPathComponent()).write(to: to)
    }

    static func word(_ markdown: String, baseURL: URL?) throws -> Data {
        let html = MarkdownHTML.page(body: MarkdownHTML.render(markdown), baseURL: baseURL, dark: false)
        let text = try NSAttributedString(
            data: Data(html.utf8),
            options: [
                .documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue
            ],
            documentAttributes: nil)
        return try text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    }
}

/// Waits for a print operation run as a sheet to end.
@MainActor
final class PrintDone: WaitOnce {
    /// AppKit calls it on the thread the saving ran on, not always the main one.
    @objc nonisolated func printOperationDidRun(
        _: NSPrintOperation, success: Bool, contextInfo _: UnsafeMutableRawPointer?
    ) {
        Task { @MainActor in finish(success) }
    }
}
