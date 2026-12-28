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
}
