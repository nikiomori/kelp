import AppKit
import Core
import DesignKit
import ImageIO
import KelpKit
import PDFKit
import Quartz
import UniformTypeIdentifiers

/// Read-only previews for files the editor shouldn't open: PDFs through PDFKit, images in an `ImagePreview` (which can
/// be copied), and everything else that Quick Look can show.
@MainActor
enum Preview {
    /// Whether the file at `url` is shown without reading it as text. A zip shows its name and size.
    static func canPreview(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip" || FilePreviews.kind(url.path) == .always
    }

    /// Returns the preview view for `url`. A PDF's or image's bytes are read off the main thread, so a file on a slow
    /// volume can't stall the window.
    static func view(for url: URL, app: AppModel) async -> NSView {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .pdf) == true,
            let bytes = await Task.detached(operation: { FileManager.default.contents(atPath: url.path) }).value,
            let doc = PDFDocument(data: bytes)
        {
            let pdfView = LinkedPDFView(app: app)
            pdfView.document = doc
            pdfView.autoScales = true
            pdfView.displayMode = .singlePageContinuous
            return pdfView
        }
        if type?.conforms(to: .image) == true,
            let (image, bytes) = await Task.detached(operation: { Self.picture(at: url.path) }).value
        {
            return ImagePreview(image: image, url: url, bytes: bytes)
        }
        let quickLookView = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        quickLookView.previewItem = url as NSURL
        quickLookView.shouldCloseWithWindow = false
        return quickLookView
    }

    /// The picture at `path` and its bytes. Nil when it can't be read as one, and for one too big to hold in memory
    /// (a Photoshop file), which Quick Look draws from the disk.
    nonisolated static func picture(at path: String) -> (NSImage, Data)? {
        var st = stat()
        guard stat(path, &st) == 0, st.st_size <= Unopenable.openLimit,
            let bytes = FileManager.default.contents(atPath: path), let image = decoded(bytes) ?? NSImage(data: bytes)
        else { return nil }
        return (image, bytes)
    }

    /// The picture decoded now, because NSImage decodes one as it is first drawn, on the main thread: a big PNG held
    /// the window for half a second. Nil for one that NSImage has to read: it moves or has several pages, is turned by
    /// its camera, or is made of shapes (an SVG).
    private nonisolated static func decoded(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            facts[kCGImagePropertyOrientation] as? Int ?? 1 == 1,
            let whole = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: whole), image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        return image
    }
}

/// A file's preview that follows the file. When the file is written over (a new render of a video, an image), the
/// preview is built again, because Quick Look, PDFKit and an image read once keep showing the old content. A PDF keeps
/// its page and zoom. When the file is deleted, or is half written, the preview stays as it is.
@MainActor
final class FollowedPreview {
    let view = NSView()
    /// Says what the file is and what there is to know of it, under the preview, and holds what can be done with it.
    let bar: EditorStatusBar
    private(set) var shown: NSView
    /// The file version on screen. It is nil until the daemon pushes the first version, which is the one already shown.
    private var stamp: FileStamp?
    private let version: Watched
    /// Set when the tab was focused while the file was still being read, so the preview takes the keys once it shows.
    private var focusWhenShown = false

    init(url: URL, app: AppModel) {
        bar = EditorStatusBar(url: url)
        bar.editing = false   // no caret, no indentation
        shown = NSView()   // until the file is read
        view.pin(shown)
        // A big PDF or video on a slow disk says it is coming, once that has taken a second.
        let wait = LoadingView()
        wait.place(in: view)
        wait.wait(String(localized: "Reading the file…"))
        version = Watched(.file, in: app)
        version.key = url.path
        Task { [weak self] in
            let first = await Preview.view(for: url, app: app)
            await wait.settled()
            wait.dismiss()
            self?.show(first)
        }
        track(owner: self) {
            app.latest(FileEvent.self, url.path)?.stamp
        } changed: { [weak self] now in
            guard let self, let now, now != stamp else { return }
            defer { stamp = now }
            if stamp != nil { Task { [weak self] in self?.show(await Preview.view(for: url, app: app)) } }
        }
    }

    /// Gives the preview the keys, so ⌘C copies from it and the arrows scroll it.
    func focus() {
        if shown.acceptsFirstResponder { shown.window?.makeFirstResponder(shown) } else { focusWhenShown = true }
    }

    func show(_ next: NSView) {
        // What a program writes in steps can't be read in between: the last whole version stays until the next one.
        if shown is ImagePreview, !(next is ImagePreview) { return }
        if let pdf = shown as? LinkedPDFView {
            if let document = (next as? LinkedPDFView)?.document { pdf.showAgain(document) }
            return
        }
        let focused = focusWhenShown || shown.window?.firstResponder === shown
        focusWhenShown = false
        (shown as? QLPreviewView)?.close()   // otherwise its player keeps playing the old file
        shown.removeFromSuperview()
        shown = next
        view.pin(next)
        if focused { next.window?.makeFirstResponder(next) }
    }
}

/// An image shown as a tab, as Xcode does: centered, and never larger than its own size. ⌘C or Copy Image in its menu
/// puts the image on the pasteboard as the file's own bytes (so a GIF keeps its frames), and also as PNG for apps (and
/// agents) that only read PNG.
@MainActor
final class ImagePreview: NSImageView {
    private let url: URL
    /// The file's bytes as read off the main thread, which ⌘C writes, so a copy never reads a slow volume on a key.
    private let bytes: Data?

    init(image: NSImage, url: URL, bytes: Data? = nil) {
        self.url = url
        self.bytes = bytes
        super.init(frame: .zero)
        // One pixel is one point, as in a browser. NSImage would size the image by the file's DPI, so a PNG without
        // 72-dpi metadata would come out huge.
        if let rep = image.representations.first, rep.pixelsWide > 0 {
            image.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        self.image = image
        imageScaling = .scaleProportionallyDown
        animates = true
        focusRingType = .none
        // The view's natural size is the image's size, so at the default priority a big image would push the window
        // past the screen.
        for orientation in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            setContentCompressionResistancePriority(.defaultLow, for: orientation)
        }
        menu = NSMenu()
        menu?.add(String(localized: "Copy Image")) { [weak self] in self?.copy(nil) }
        if let menu {
            menu.addItem(.separator())
            WorkspaceActions.addLocate(to: menu, path: url.path)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(copy(_:)) || super.validateMenuItem(item)
    }

    @objc func copy(_ sender: Any?) {
        guard let image else { return }
        copyPicture(image, bytes: bytes, type: UTType(filenameExtension: url.pathExtension))
    }
}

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
/// would ask itself forever.
@MainActor
final class LinkedPDFView: PDFView {
    let links: PDFLinks
    init(app: AppModel) {
        links = PDFLinks(app: app)
        super.init(frame: .zero)
        delegate = links   // without a delegate, PDFKit opens any link in the app for its scheme
    }

    /// Shows a new version of the document at the page, place and zoom the last one is read at, as LaTeX or Typst makes
    /// one at every save. PDFKit draws the new pages a moment later: the old ones' picture stays on top until then.
    func showAgain(_ next: PDFDocument) {
        let old = pictureForSwitch(), keys = window?.firstResponder as? NSView
        let pagesHadKeys = documentView.map { keys?.isDescendant(of: $0) == true } ?? false
        let page = currentPage.flatMap { document?.index(for: $0) } ?? 0
        let place = documentView?.visibleRect.origin ?? .zero, zoom = autoScales ? nil : scaleFactor
        document = nil   // given others while it has pages, a view shows none for 0.3 s; an empty one, for 0.05 s
        document = next
        if let zoom { scaleFactor = zoom }
        layoutDocumentView()   // the place can't be scrolled to before the pages have their sizes
        if let same = next.page(at: min(page, next.pageCount - 1)) { go(to: same) }
        documentView?.scroll(place)
        if pagesHadKeys { window?.makeFirstResponder(self) }   // after a click in them; the pages are others now
        if let old { leave(old, after: Motion.base, shrinking: false) }
    }
    required init?(coder: NSCoder) { fatalError() }
}
