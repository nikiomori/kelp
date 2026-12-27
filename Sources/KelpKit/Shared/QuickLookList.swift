import AppKit
import Quartz

/// Quick Look (Space) for a list's selection, `url` read each time the panel asks. The list's controller passes the
/// panel on from its `beginPreviewPanelControl` and `endPreviewPanelControl` (Quick Look's responder chain); `key`
/// gets the keys pressed in the preview first (true: handled).
@MainActor
package final class QuickLookList: NSObject, @preconcurrency QLPreviewPanelDataSource,
    @preconcurrency QLPreviewPanelDelegate
{
    private let urls: () -> [URL?], key: ((NSEvent) -> Bool)?

    package convenience init(url: @escaping () -> URL?, key: ((NSEvent) -> Bool)? = nil) {
        self.init(urls: { url().map { [$0] } ?? [] }, key: key)
    }
    /// Quick Look on several files, which ← and → step through and the panel's index sheet shows together. nil stands
    /// for one that isn't there yet: the panel asks for it again when it is refreshed.
    package init(urls: @escaping () -> [URL?], key: ((NSEvent) -> Bool)? = nil) { (self.urls, self.key) = (urls, key) }

    package func toggle() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }
        panel.makeKeyAndOrderFront(nil)
        if panel.dataSource == nil {   // the key window's responder chain didn't lead here
            control(panel)
            panel.reloadData()
        }
    }

    /// Gives this the panel, or with `false` takes it back.
    package func control(_ panel: QLPreviewPanel, _ on: Bool = true) {
        panel.dataSource = on ? self : nil
        panel.delegate = on ? self : nil
    }

    package func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls().count }
    package func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let urls = urls()
        guard urls.indices.contains(index) else { return nil }
        return urls[index].map { $0 as NSURL } ?? Awaited()
    }
    private final class Awaited: NSObject, QLPreviewItem { let previewItemURL: URL? = nil }
    package func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        event.flatMap { key?($0) } ?? false
    }
}
