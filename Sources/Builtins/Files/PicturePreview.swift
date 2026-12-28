import AppKit
import DesignKit
import KelpKit
import UniformTypeIdentifiers

/// A picture in its tab, as Preview shows one: it opens as large as fits, never above its own size, and follows the
/// tab's size until it is zoomed. Then it scrolls, and two fingers zoom it further.
@MainActor
final class PicturePreview: NSScrollView, PreviewInBar, ZoomingPreview {
    let picture: ImagePreview
    private let app: AppModel
    /// "1440 × 900" and "212 KB", in the bar.
    private let measure = EditorStatusBar.fact(""), weight = EditorStatusBar.fact("")
    private lazy var zoomButton = ZoomButton(self, app: app)
    /// Whether the picture is as large as fits. It has nowhere to scroll then, so it needs no scrollers.
    private var fits = true { didSet { (hasVerticalScroller, hasHorizontalScroller) = (!fits, !fits) } }

    /// `checkered` puts squares behind the picture, for one that may be transparent in places.
    init(_ picture: ImagePreview, app: AppModel, checkered: Bool = false) {
        (self.picture, self.app) = (picture, app)
        super.init(frame: .zero)
        contentView = MiddleClip()
        drawsBackground = false
        documentView = checkered ? Checkers(picture) : picture
        allowsMagnification = true
        (minMagnification, maxMagnification) = (0.01, 16)   // the least fits a picture of 50,000 pixels
        autohidesScrollers = true
        menu = picture.menu   // for a click beside the picture
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
        measureUp()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows a new version of the picture at the place and zoom the last one is looked at.
    func showAgain(_ image: NSImage, bytes: Data?) {
        picture.show(image, bytes: bytes)
        measureUp()
        needsLayout = true
    }

    private func measureUp() {
        let size = picture.image?.size ?? .zero
        picture.setFrameSize(size)
        documentView?.setFrameSize(size)   // the squares, when it has them
        measure.stringValue = "\(Int(size.width)) × \(Int(size.height))"
        weight.stringValue = picture.bytes.map { DesignKit.bytes($0.count, file: true) } ?? ""
    }

    // MARK: the bar and the keys

    func fill(_ bar: EditorStatusBar) {
        bar.show(facts: [measure, weight])
        bar.show(actions: [zoomButton.view])
    }
    var keys: NSView { picture }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(picture) }

    // MARK: zoom

    var zoom: CGFloat? { bounds.isEmpty ? nil : magnification }
    var isFitted: Bool? { fits }

    func fit() {
        fits = true
        place(at: fitting)
    }

    func show(at zoom: CGFloat) {
        fits = false
        place(at: min(max(zoom, minMagnification), maxMagnification))
    }

    override func layout() {
        super.layout()
        if fits { place(at: fitting) }
    }

    /// The largest size that fits, never above the picture's own. It is rounded down, as a hair too large would have
    /// the picture scroll.
    private var fitting: CGFloat {
        let size = documentView?.frame.size ?? .zero
        guard size.width > 0, size.height > 0, !bounds.isEmpty else { return 1 }
        let most = min(1, bounds.width / size.width, bounds.height / size.height)
        return max((most * 10000).rounded(.down) / 10000, minMagnification)
    }

    /// Zooms round what is in the middle now, and puts a picture smaller than the tab in its middle.
    private func place(at zoom: CGFloat) {
        let seen = contentView.bounds
        // Compared loosely: a zoom read back is a hair off, and setting it again would lay the view out without end.
        if abs(magnification / zoom - 1) > 0.001 {
            setMagnification(zoom, centeredAt: NSPoint(x: seen.midX, y: seen.midY))
        }
        contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin)
        zoomButton.follow()
    }

    override func magnify(with event: NSEvent) {
        fits = false
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        fits = false
        super.smartMagnify(with: event)
    }

    /// The picture was scrolled or zoomed, by two fingers too.
    @objc private func moved() { zoomButton.follow() }
}

/// Keeps what is smaller than the room it has in the middle of it, where a clip view puts it in a corner.
private final class MiddleClip: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var seen = super.constrainBoundsRect(proposed)
        guard let shown = documentView?.frame else { return seen }
        if seen.width > shown.width { seen.origin.x = shown.midX - seen.width / 2 }
        if seen.height > shown.height { seen.origin.y = shown.midY - seen.height / 2 }
        return seen
    }
}

/// The squares behind a picture that is transparent in places, as picture editors draw them: a white drawing would be
/// nothing on a white tab.
private final class Checkers: NSView {
    init(_ picture: NSView) {
        super.init(frame: .zero)
        addSubview(picture)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        // A big picture has bigger squares, so there are never more than a hundred in a row to draw.
        let side = max(Metrics.gapWide, max(bounds.width, bounds.height) / 100), seen = dirtyRect.intersection(bounds)
        guard !seen.isEmpty else { return }
        let columns = Int(seen.minX / side)...Int(seen.maxX / side)
        let squares = (Int(seen.minY / side)...Int(seen.maxY / side)).flatMap { row in
            columns.filter { ($0 + row).isMultiple(of: 2) }.map { column in
                NSRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side)
                    .intersection(bounds)
            }
        }
        NSColor.quaternaryLabelColor.setFill()
        NSGraphicsContext.current?.cgContext.fill(squares)
    }
}

/// A file's picture. ⌘C or Copy Image in its menu puts the image on the pasteboard as the file's own bytes (so a GIF
/// keeps its frames), and also as PNG for apps (and agents) that only read PNG.
@MainActor
final class ImagePreview: NSImageView {
    private let url: URL
    /// The file's bytes as read off the main thread, which ⌘C writes, so a copy never reads a slow volume on a key.
    private(set) var bytes: Data?

    init(image: NSImage, url: URL, bytes: Data? = nil) {
        self.url = url
        super.init(frame: .zero)
        show(image, bytes: bytes)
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

    func show(_ image: NSImage, bytes: Data?) {
        // One pixel is one point, as in a browser. NSImage would size the image by the file's DPI, so a PNG without
        // 72-dpi metadata would come out huge.
        if let rep = image.representations.first, rep.pixelsWide > 0 {
            image.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        self.image = image
        self.bytes = bytes
    }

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
