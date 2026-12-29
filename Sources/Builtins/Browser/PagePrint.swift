// The page on paper: from Kelp's menu, or from a button of the page's own.
import AppKit
import DesignKit
import WebKit

extension BrowserTab {
    func printPage() {
        guard let window = view.window, asked.printed == nil else { return NSSound.beep() }
        asked.printed = { withExtendedLifetime(self) {} }
        Self.runPrint(web.printOperation(with: .shared), window, self)
    }

    /// What WebKit calls when a page prints itself (`print()`). The page waits until that is done: many a receipt
    /// closes its window next.
    /// Limit: it isn't public. Without it such a button does nothing.
    @objc(_webView:printFrame:pdfFirstPageSize:completionHandler:)
    func webView(
        _ webView: WKWebView, prints frame: NSObject, firstPage: CGSize, done: @escaping @MainActor () -> Void
    ) {
        if agent || agentAnswers {
            noteDialog("the page's print dialog → closed")
            return done()
        }
        guard let window = view.window, asked.printed == nil else { return done() }
        asked.printed = { withExtendedLifetime(self, done) }
        Self.runPrint(printing(frame), window, self)
    }
    /// Only the frame that asked, as a page that prints a document keeps it in one of its own.
    private func printing(_ frame: NSObject) -> NSPrintOperation {
        let ofFrame = Selector(("_printOperationWithPrintInfo:forFrame:"))
        let made = web.responds(to: ofFrame) ? web.perform(ofFrame, with: NSPrintInfo.shared, with: frame) : nil
        return made?.takeUnretainedValue() as? NSPrintOperation ?? web.printOperation(with: .shared)
    }

    /// A test's stands in for the Mac's sheet.
    static var runPrint: (NSPrintOperation, NSWindow, BrowserTab) -> Void = { job, window, tab in
        job.view?.frame = tab.web.bounds   // WebKit prints blank sheets from a view with no size
        job.runModal(for: window, delegate: tab, didRun: #selector(printed), contextInfo: nil)
    }
    @objc func printed(_ job: NSPrintOperation, went: Bool, context: UnsafeMutableRawPointer?) {
        let done = asked.printed
        asked.printed = nil
        done?()
    }
}
