import AppKit
import Core
import DesignKit
import ImageIO
import KelpKit
import PDFKit
import Quartz
import UniformTypeIdentifiers

/// Read-only previews for files the editor shouldn't open: PDFs through PDFKit (`LinkedPDFView`), images in a
/// `PicturePreview`, and everything else that Quick Look can show.
@MainActor
enum Preview {
    /// Whether the file at `url` is shown without reading it as text. An archive shows what is inside it. An SVG is
    /// read, as its picture and its text take turns (`SVGPicture`).
    static func canPreview(_ url: URL) -> Bool {
        ArchiveName.stem(url.path) != nil || FilePreviews.kind(url.path) == .always && !SVGPicture.shows(url.path)
    }

    /// Returns the preview view for `url`. A PDF's or image's bytes are read off the main thread, so a file on a slow
    /// volume can't stall the window.
    static func view(for url: URL, app: AppModel) async -> NSView {
        if ArchiveName.stem(url.path) != nil { return await ArchiveView.of(url, app: app) }
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .pdf) == true,
            let bytes = await Task.detached(operation: { FileManager.default.contents(atPath: url.path) }).value,
            let doc = PDFDocument(data: bytes)
        {
            let pdfView = LinkedPDFView(app: app)
            pdfView.show(doc, bytes: bytes)
            pdfView.autoScales = true
            pdfView.displayMode = .singlePageContinuous
            return pdfView
        }
        if type?.conforms(to: .image) == true,
            let (image, bytes) = await Task.detached(operation: { Self.picture(at: url.path) }).value
        {
            return PicturePreview(ImagePreview(image: image, url: url, bytes: bytes), app: app)
        }
        return OfficePreview.shows(url) ? OfficePreview.of(url, app: app) : quickLook(url)
    }

    static func quickLook(_ url: URL) -> QLPreviewView {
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
    /// What a PDF's own menu does for Send to Agent.
    var onSend: (() -> Void)?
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
        let keys = (shown as? any PreviewInBar)?.keys ?? shown
        if keys.acceptsFirstResponder { keys.window?.makeFirstResponder(keys) } else { focusWhenShown = true }
    }

    func show(_ next: NSView) {
        // What a program writes in steps can't be read in between: the last whole version stays until the next one.
        if let picture = shown as? PicturePreview {
            if let next = (next as? PicturePreview)?.picture, let image = next.image {
                picture.showAgain(image, bytes: next.bytes)
            }
            return
        }
        if let pdf = shown as? LinkedPDFView {
            if let next = next as? LinkedPDFView, let document = next.document {
                pdf.showAgain(document, bytes: next.bytes)
            }
            return
        }
        if let archive = shown as? ArchiveView {
            if let next = next as? ArchiveView { archive.showAgain(next) }
            return
        }
        let focused = focusWhenShown || (shown.window?.firstResponder as? NSView)?.isDescendant(of: shown) == true
        focusWhenShown = false
        (shown as? QLPreviewView)?.close()   // otherwise its player keeps playing the old file
        (shown as? OfficePreview)?.close()
        shown.removeFromSuperview()
        shown = next
        view.pin(next)
        (next as? LinkedPDFView)?.onSend = onSend
        (next as? any PreviewInBar)?.fill(bar)
        if focused { focus() }
    }
}
