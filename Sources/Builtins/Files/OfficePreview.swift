import AppKit
import Core
import DesignKit
import KelpKit
import Quartz
import UniformTypeIdentifiers
import WebKit

/// A Word, Excel or PowerPoint file, one of Pages, Numbers or Keynote, an RTF or an ODT, as Quick Look draws it. Quick
/// Look puts most of them on a web page in a view of its own, a moment after it is given the file; ⌘F looks through
/// that page while it is there. The bar opens the file in its own app, to change it.
/// Limit: a file written again is drawn from its top, a Word file at 100%.
@MainActor
class OfficePreview: NSView, NSMenuItemValidation, PreviewInBar {
    fileprivate let url: URL, app: AppModel
    private let quickLook: QLPreviewView
    /// ⌘F on the page it was made for: Quick Look may make another.
    private var finding: (web: WKWebView, find: WebFind)?

    /// Whether the file at `url` is one of these, by its ending.
    static func shows(_ url: URL) -> Bool { isKind(of: kinds, url) }
    private static func isKind(of beginnings: [String], _ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension)?.identifier else { return false }
        return beginnings.contains { type.hasPrefix($0) }
    }
    private static let kinds = [
        "com.microsoft.word.", "com.microsoft.excel.", "com.microsoft.powerpoint.", "org.openxmlformats.",
        "com.apple.iwork.", "public.rtf", "org.oasis-open.opendocument.text"
    ]
    private static let word = ["com.microsoft.word.", "org.openxmlformats.wordprocessingml."]
    private static let excel = ["org.openxmlformats.spreadsheetml."]

    /// The preview for the file at `url`, by its ending.
    static func of(_ url: URL, app: AppModel) -> OfficePreview {
        isKind(of: word, url) ? WordPreview(url, app: app) : OfficePreview(url, app: app)
    }

    init(_ url: URL, app: AppModel) {
        (self.url, self.app) = (url, app)
        quickLook = Preview.quickLook(url)
        super.init(frame: .zero)
        pin(quickLook)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Lets go of the file, once a newer version took its place.
    func close() { quickLook.close() }

    var keys: NSView { web ?? quickLook }

    /// Quick Look's page, while it has one.
    fileprivate var web: WKWebView? { Self.web(in: quickLook) }
    private static func web(in view: NSView) -> WKWebView? {
        view as? WKWebView ?? view.subviews.lazy.compactMap { web(in: $0) }.first
    }

    // MARK: the bar

    /// What the bar's end has before the file's own app.
    fileprivate var tools: [NSView] { [] }

    func fill(_ bar: EditorStatusBar) {
        bar.show(actions: tools + [ownAppButton()].compactMap(\.self))
        guard Self.isKind(of: Self.excel, url) else { return }
        Task { [weak self, weak bar, app, url] in
            let isCut = await OfficePreview.isCut(url.path, app: app)
            guard self != nil else { return }   // a newer version took its place and says it for itself
            let rows = OfficePreview.mostRows.formatted()
            bar?.show(
                facts: isCut ? [EditorStatusBar.fact(String(localized: "Only the first \(rows) rows are shown"))] : [])
        }
    }

    /// "Open in Numbers". None when no app opens the file, and for the copy of a file on a host or in an archive, as
    /// what is changed there never reaches it.
    private func ownAppButton() -> NSView? {
        let path = url.path
        guard RemoteHost.copied(path) == nil, ArchiveCopies.origin(path) == nil,
            let own = WorkspaceActions.ownApp(of: path)
        else { return nil }
        return EditorStatusBar.button(String(localized: "Open in \(own.name)")) {
            WorkspaceActions.open(path, with: own.app)
        }
    }

    // MARK: Excel's rows

    /// Quick Look draws a sheet's rows up to this one and says nothing of the others.
    private static let mostRows = 4096

    /// Whether a sheet of the workbook at `path` has a row Quick Look leaves out. A row says its number, so the first
    /// one past the last drawn settles it; the size a sheet gives at its start may be missing or wrong. False when it
    /// can't be told, or not in ten seconds.
    static func isCut(_ path: String, app: AppModel) async -> Bool {
        await Shell.exec(app, ["/bin/sh", "-c", findRow, "sh", path], timeout: 10).stdout.hasPrefix("more")
    }
    private static let findRow = #"""
        export LC_ALL=C
        /usr/bin/bsdtar -tf "$1" 'xl/worksheets/*.xml' | head -n 50 | while IFS= read -r sheet; do
          /usr/bin/bsdtar -xOf "$1" "$sheet" | tr '<' '\n' |
            grep -qE '^row( [^>]*)? r="(409[7-9]|4[1-9][0-9]{2}|[5-9][0-9]{3}|[1-9][0-9]{4,})"' && echo more && break
        done
        """#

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

/// A Word file, which can be shown larger or smaller. Its lines break anew as the words grow, so there is no size that
/// fits.
@MainActor
final class WordPreview: OfficePreview, ZoomingPreview {
    private lazy var zoomButton = ZoomButton(self, app: app)
    fileprivate override var tools: [NSView] { [zoomButton.view] }

    var zoom: CGFloat? { web?.pageZoom ?? 1 }
    var isFitted: Bool? { nil }
    func fit() {}

    func show(at zoom: CGFloat) {
        guard let web else { return NSSound.beep() }   // Quick Look is still at it
        web.pageZoom = min(max(zoom, 0.25), 4)
        zoomButton.follow()
    }
}
