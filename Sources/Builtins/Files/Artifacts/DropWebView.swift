import AppKit
import KelpKit
import WebKit

/// A web view that lets its tab take files dropped from Finder first (`onFiles`, with where they were dropped in the
/// page's own points); what the tab doesn't take goes to WebKit as before.
final class DropWebView: WKWebView {
    var onFiles: (([URL], NSPoint) -> Bool)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onFiles != nil && !sender.draggingPasteboard.fileURLs.isEmpty ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onFiles != nil && !sender.draggingPasteboard.fileURLs.isEmpty ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let p = convert(sender.draggingLocation, from: nil)
        let inPage = NSPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
        if let onFiles, case let urls = sender.draggingPasteboard.fileURLs, !urls.isEmpty, onFiles(urls, inPage) {
            return true
        }
        return super.performDragOperation(sender)
    }
}
