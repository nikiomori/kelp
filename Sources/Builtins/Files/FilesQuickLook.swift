import AppKit
import Core
import KelpKit
import Quartz

/// Quick Look (Space) for the tree's selection; ↑↓ in the preview walk the tree, like Finder.
extension FilesPanel {
    func makeQuickLook() -> QuickLookList {
        QuickLookList(urls: { [weak self] in self?.looked ?? [] }) { [weak self] event in
            guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
            self?.outline.keyDown(with: event)
            return true
        }
    }
    /// The selected file; nil in it stands for one still being copied from its host.
    var looked: [URL?] {
        guard let node = outline.item(atRow: outline.selectedRow) as? FileNode else { return [] }
        let path = root + "/" + node.path
        guard RemoteHost.containing(path) != nil else { return [URL(fileURLWithPath: path)] }
        return node.children == nil ? [hostLooks.copy(of: path)] : []
    }
    @objc func togglePreview() {
        hostLooks.forget()
        quickLook.toggle()
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    // QuickLook asks the responder chain on the main thread; its informal protocol isn't annotated.
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { quickLook.control(panel) }
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { quickLook.control(panel, false) }
    }
}
