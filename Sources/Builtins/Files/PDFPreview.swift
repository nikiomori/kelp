import AppKit
import DesignKit
import KelpKit
import PDFKit

/// Sends links clicked in a PDF through the preview's rules (`PreviewLinks.target`). A repo's PDF can link to an app it
/// ships or to another app's scheme, and PDFKit on its own would open either one.
@MainActor
final class PDFLinks: NSObject, @MainActor PDFViewDelegate {
    private let app: AppModel
    init(app: AppModel) { self.app = app }
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) { PreviewLinks.open(url, in: app) }
}

/// A PDF view that keeps its own link delegate alive, because PDFView holds its delegate weakly. The delegate is a
/// separate object because PDFView forwards to its delegate what it can't answer, so a view that was its own delegate
/// would ask itself forever. The bar under it says which page is read and how large, as they change.
@MainActor
final class LinkedPDFView: PDFView, PreviewInBar, ZoomingPreview {
    let links: PDFLinks
    private let app: AppModel
    /// The document's bytes, which ⌘F reads a document of its own from (`PDFWords`).
    private(set) var bytes = Data()
    private(set) lazy var finder = PDFFind(self)
    /// Hands the file, or the words selected in it, to the agent. Nil inside another page, which has no Send to Agent.
    var onSend: (() -> Void)?
    /// "Page 3 of 12". A click asks for a page to go to.
    private lazy var pageButton = EditorStatusBar.button(
        "", tip: app.extensions.hint(String(localized: "Go to Page…"), "editor.goToLine")
    ) { [weak self] in self?.askPage() }
    private lazy var zoomButton = ZoomButton(self, app: app)

    init(app: AppModel) {
        self.app = app
        links = PDFLinks(app: app)
        super.init(frame: .zero)
        delegate = links   // without a delegate, PDFKit opens any link in the app for its scheme
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: self)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(otherPagesInSight), name: .PDFViewVisiblePagesChanged, object: self)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ document: PDFDocument, bytes: Data) {
        self.document = document
        self.bytes = bytes
    }

    /// Shows a new version of the document at the page, place and zoom the last one is read at, as LaTeX or Typst makes
    /// one at every save. PDFKit draws the new pages a moment later: the old ones' picture stays on top until then.
    func showAgain(_ next: PDFDocument, bytes: Data) {
        let old = pictureForSwitch(), keys = window?.firstResponder as? NSView
        let pagesHadKeys = documentView.map { keys?.isDescendant(of: $0) == true } ?? false
        let page = currentPage.flatMap { document?.index(for: $0) } ?? 0
        let place = documentView?.visibleRect.origin ?? .zero, zoom = autoScales ? nil : scaleFactor
        document = nil   // given others while it has pages, a view shows none for 0.3 s; an empty one, for 0.05 s
        show(next, bytes: bytes)
        if let zoom { scaleFactor = zoom }
        layoutDocumentView()   // the place can't be scrolled to before the pages have their sizes
        if let same = next.page(at: min(page, next.pageCount - 1)) { go(to: same) }
        documentView?.scroll(place)
        if pagesHadKeys { window?.makeFirstResponder(self) }   // after a click in them; the pages are others now
        if let old { leave(old, after: Motion.base, shrinking: false) }
        moved()   // it may have more pages, or fewer
        finder.again()
    }

    // MARK: the bar

    func fill(_ bar: EditorStatusBar) {
        bar.show(facts: [pageButton])
        bar.show(actions: [zoomButton.view])
        moved()
    }

    /// Another page is read, or the zoom changed, as the tab's size changes a fitted one's too.
    @objc private func moved() {
        zoomButton.follow()
        guard let document, let page = currentPage else { return }
        let title = String(localized: "Page \(document.index(for: page) + 1) of \(document.pageCount)")
        if pageButton.title != title { pageButton.title = title }
    }

    // MARK: find

    /// Answers Edit › Find, which PDFKit's view doesn't.
    @objc func performFindPanelAction(_ sender: Any?) {
        finder.perform(NSFindPanelAction(rawValue: UInt((sender as? NSMenuItem)?.tag ?? 1)))
    }
    @objc private func otherPagesInSight() { finder.mark() }

    // MARK: the words selected

    /// The words selected, as an agent is given them after the file's path: the page they are on, as the bar counts
    /// them, and a quote of each line. Nil with nothing selected.
    var quote: String? {
        guard let document, let selection = currentSelection else { return nil }
        let lines = (selection.string ?? "").split(whereSeparator: \.isNewline).map { "> " + $0 }
        let pages = selection.pages.map { document.index(for: $0) + 1 }
        guard !lines.isEmpty, let first = pages.min(), let last = pages.max() else { return nil }
        let place = first == last ? "page \(first)" : "pages \(first)-\(last)"
        return ", \(place):\n" + lines.joined(separator: "\n") + "\n"
    }

    /// PDFKit's own menu, with Send to Agent at its end.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard onSend != nil else { return super.menu(for: event) }
        let menu = super.menu(for: event) ?? NSMenu()
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let send = menu.add(String(localized: "Send to Agent")) { [weak self] in self?.onSend?() }
        app.extensions.showKey("editor.sendToAgent", on: send)
        return menu
    }

    // MARK: pages and zoom

    /// Asks for the number of a page and goes there.
    func askPage() {
        guard let document, let page = currentPage else { return NSSound.beep() }
        let now = document.index(for: page) + 1, count = document.pageCount
        Task { [weak self] in
            let answer = await prompt(
                String(localized: "Go to which page?"), String(localized: "From 1 to \(count)"), initial: "\(now)")
            if let answer { self?.showPage(answer) }
        }
    }

    /// Goes to the page with that number; past the end, to the last one.
    func showPage(_ number: String) {
        guard let document, document.pageCount > 0, let number = Int(number.trimmingCharacters(in: .whitespaces)),
            let page = document.page(at: min(max(number, 1), document.pageCount) - 1)
        else { return NSSound.beep() }
        go(to: page)
    }

    var zoom: CGFloat? { bounds.isEmpty ? nil : scaleFactor }
    var isFitted: Bool? { autoScales }

    func fit() {
        autoScales = true
        zoomButton.follow()
    }

    func show(at zoom: CGFloat) {
        scaleFactor = zoom   // PDFKit keeps it within its limits, and stops fitting the page
        zoomButton.follow()
    }
}
