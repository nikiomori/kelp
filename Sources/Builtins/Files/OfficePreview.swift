import AppKit
import DesignKit
import KelpKit
import Quartz
import UniformTypeIdentifiers
import WebKit

/// A Word, Excel or PowerPoint file, one of Pages, Numbers or Keynote, an RTF or an ODT, as Quick Look draws it. Quick
/// Look puts most of them on a web page in a view of its own, a moment after it is given the file; ⌘F looks through
/// that page while it is there.
@MainActor
final class OfficePreview: NSView, NSMenuItemValidation, PreviewInBar {
    private let url: URL, app: AppModel
    private let quickLook: QLPreviewView
    /// ⌘F on the page it was made for: Quick Look may make another.
    private var finding: (web: WKWebView, find: WebFind)?

    /// Whether the file at `url` is one of these, by its ending.
    static func shows(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension)?.identifier else { return false }
        return kinds.contains { type.hasPrefix($0) }
    }
    private static let kinds = [
        "com.microsoft.word.", "com.microsoft.excel.", "com.microsoft.powerpoint.", "org.openxmlformats.",
        "com.apple.iwork.", "public.rtf", "org.oasis-open.opendocument.text"
    ]

    init(_ url: URL, app: AppModel) {
        (self.url, self.app) = (url, app)
        quickLook = Preview.quickLook(url)
        super.init(frame: .zero)
        pin(quickLook)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Lets go of the file, once a newer version took its place.
    func close() { quickLook.close() }

    func fill(_ bar: EditorStatusBar) {}
    var keys: NSView { web ?? quickLook }

    /// Quick Look's page, while it has one.
    private var web: WKWebView? { Self.web(in: quickLook) }
    private static func web(in view: NSView) -> WKWebView? {
        view as? WKWebView ?? view.subviews.lazy.compactMap { web(in: $0) }.first
    }

    // MARK: find

    /// Edit › Find is off while there is no page to look through, so ⌘F beeps.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(performFindPanelAction(_:)) || web != nil
    }

    @objc func performFindPanelAction(_ sender: Any?) {
        guard let web else { return NSSound.beep() }
        if finding?.web !== web {
            for card in subviews where card is FindCard { card.removeFromSuperview() }
            let find = WebFind(web: web, world: .defaultClient, over: self, counts: false) { [weak self] in
                guard let self else { return }
                window?.makeFirstResponder(keys)
            }
            finding = (web, find)
        }
        finding?.find.perform(NSFindPanelAction(rawValue: UInt((sender as? NSMenuItem)?.tag ?? 1)))
    }
}
