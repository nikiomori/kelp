import AppKit

/// What the keys do over a file that isn't code.
extension FileTab {
    /// ⌘+, ⌘− and ⌘0 over a preview change its zoom, never the size of the code's text: one that can't be zoomed (a
    /// film) beeps.
    func zoomContent(by step: Double?) -> Bool {
        guard let shown = following?.shown ?? svg?.preview else { return false }
        if let preview = shown as? any ZoomingPreview { preview.zoom(by: step) } else { NSSound.beep() }
        return true
    }

    /// ⌘L in a PDF asks for a page. Returns false for any other file, which has lines.
    func askPage() -> Bool {
        guard let pdf = following?.shown as? LinkedPDFView else { return false }
        pdf.askPage()
        return true
    }

    /// What Send to Agent types after the file's path: the words selected in a PDF, and the page they are on.
    var quoteInPDF: String { (following?.shown as? LinkedPDFView)?.quote ?? "" }

    /// Puts Send to Agent in the menu of `preview`. A file inside another page has none: the page hands itself over.
    func offerSend(in preview: FollowedPreview) {
        if !inPage { preview.onSend = { [weak self] in self?.sendSelectionToAgent() } }
    }
}
