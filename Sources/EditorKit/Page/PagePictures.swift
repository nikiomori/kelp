import AppKit
import Markdown

/// What a page draws whole instead of its Markdown (a table, a picture, a diagram, a formula, HTML), as the app is
/// asked for it.
public struct PageObject: Hashable, Sendable {
    public let source: String
    /// The room it has across.
    public let width: CGFloat
    public init(source: String, width: CGFloat) {
        self.source = source
        self.width = width
    }
}

/// A `PageObject` drawn. `links` are where its links are, from its top left, and `drop` how far a formula in a line of
/// words goes under that line.
public struct PagePicture: Sendable {
    public var image: NSImage, size: NSSize, links: [(rect: NSRect, address: String)], drop: CGFloat
    public init(
        image: NSImage, size: NSSize, links: [(rect: NSRect, address: String)] = [], drop: CGFloat = 0
    ) {
        self.image = image
        self.size = size
        self.links = links
        self.drop = drop
    }
}

/// The pictures a page has, and the one each drawn row shows.
struct PagePictures {
    var made: [PageObject: PagePicture] = [:]
    /// What each drawn row shows, in order: an earlier picture stays until the new one is there, so nothing jumps.
    var shown: [(at: Int, picture: PagePicture?)] = []
    /// The colours changed: every picture is to be made again.
    var isStale = false
    var task: Task<Void, any Error>?
}

extension CodeEditor {
    /// Draws what a page doesn't show as words. Nil: those rows show their Markdown.
    public var drawObjects: (([PageObject]) async -> [PageObject: PagePicture])? {
        get { pageUse.draw }
        set {
            pageUse.draw = newValue
            textView.page.draws = newValue != nil
            guard showsPage else { return }
            textView.page.fit()
            textView.page.styled = nil
            textView.stylePage()
        }
    }

    /// Opens an address clicked on the page.
    public var onLink: ((String) -> Void)? {
        get { pageUse.open }
        set { pageUse.open = newValue }
    }

    /// Saves a picture for the page: its address there and its name, or nil when nothing was saved.
    public var savePicture: ((PageImage) async -> (address: String, name: String)?)? {
        get { pageUse.save }
        set { pageUse.save = newValue }
    }

    /// Gives each drawn row its picture's height, and asks for the pictures there aren't yet.
    func placePictures() {
        let page = textView.page, text = textView.string as NSString
        guard page.isOn, page.draws else { return }
        let rows = page.map.rows.filter { if case .object = $0.kind { true } else { false } }
        let column = min(PageLook.column, textView.bounds.width - 2 * textView.textContainerInset.width)
        guard column > 0 else { return }
        let old = page.pictures.shown, isSame = old.count == rows.count
        var asked: Set<PageObject> = [], missing: [PageObject] = [], heights: [(at: Int, height: CGFloat)] = []
        page.pictures.shown = rows.enumerated().map { index, row in
            let left = page.look.indent(row), isTable = row.kind == .object(.table)
            let object = PageObject(
                source: row.source(in: text),
                width: max(1, isTable ? textView.tableRoom(left: left) : column - left).rounded())
            asked.insert(object)
            let made = page.pictures.made[object]
            if made == nil || page.pictures.isStale { missing.append(object) }
            let picture = made ?? (isSame ? old[index].picture : nil)
            if page.isDrawn(row) {
                heights.append(
                    (row.text.location, max(textView.page.look.sizes.line, picture.map(fitted)?.height ?? 0)))
            }
            return (row.text.location, picture)
        }
        let before = page.heights, hasSame = heights.count == before.count
        let changed = heights.enumerated().filter { index, row in
            hasSame ? before[index].height != row.height : !before.contains { $0 == row }
        }
        page.heights = heights
        if !changed.isEmpty { textView.relayOut(changed.map { NSRange(location: $0.element.at, length: 1) }) }
        if !changed.isEmpty || !hasSame { textView.fitField() }
        if missing.isEmpty {
            page.pictures.made = page.pictures.made.filter { asked.contains($0.key) }   // not one for each width it had
            reveal()
        } else {
            ask(for: missing)
        }
    }

    private func ask(for missing: [PageObject]) {
        guard let draw = pageUse.draw else { return }
        let page = textView.page, isFirst = page.pictures.made.isEmpty
        page.pictures.task?.cancel()
        if isFirst, pageUse.waits { hideUntilDrawn() }
        page.pictures.task = Task { [weak self] in
            // Not at each step of a pane being resized, or each key in a table.
            if !isFirst { try await Task.sleep(for: .milliseconds(120)) }
            let made = await draw(missing)
            guard !Task.isCancelled, let self else { return }
            if page.pictures.isStale { page.pictures.made = [:] }
            page.pictures.isStale = false
            // One that couldn't be drawn isn't asked for again: it takes a line, and a click opens it.
            let empty = PagePicture(image: NSImage(), size: .zero)
            for object in missing { page.pictures.made[object] = made[object] ?? empty }
            placePictures()
            textView.needsDisplay = true
        }
    }

    /// A page just opened shows once its pictures are there, in one piece. It doesn't wait long for them.
    private func hideUntilDrawn() {
        pageUse.waits = false
        textView.alphaValue = 0
        _ = Task { [weak self] in
            try await Task.sleep(for: .milliseconds(600))
            self?.reveal()
        }
    }
    func reveal() {
        pageUse.waits = false
        if textView.alphaValue == 0 { textView.alphaValue = 1 }
    }

    /// The size a picture is shown at.
    /// Limit: a table wider than the pane is drawn smaller, as a picture can't scroll sideways.
    func fitted(_ picture: PagePicture) -> NSSize {
        let most = textView.bounds.width - 2 * textView.textContainerInset.width
        let room = max(most, textView.bounds.width - textView.textContainerInset.width - PageLook.codePadding)
        guard picture.size.width > room, room > 0 else { return picture.size }
        return NSSize(width: room, height: (picture.size.height * room / picture.size.width).rounded(.up))
    }

    /// The drawn row at a point of the text view, and where its picture is.
    func object(at point: NSPoint) -> (row: PageMap.Row, picture: PagePicture?, frame: NSRect)? {
        let page = textView.page
        guard page.isOn, page.draws else { return nil }
        for (index, shown) in page.pictures.shown.enumerated() where shown.at < textView.length {
            let row = page.map.rows[page.map.row(at: shown.at)]
            guard page.isDrawn(row) else { continue }
            let frame = pictureFrame(row, page.pictures.shown[index].picture)
            if frame.contains(point) { return (row, shown.picture, frame) }
        }
        return nil
    }

    func pictureFrame(_ row: PageMap.Row, _ picture: PagePicture?) -> NSRect {
        let line = textView.lineRect(at: row.text.location), origin = textView.textContainerOrigin
        var size = picture.map(fitted) ?? .zero
        // One with nothing to see (a comment, a tag alone) still can be clicked.
        if size.height < 1 { size = NSSize(width: PageLook.column, height: line.height) }
        return NSRect(origin: NSPoint(x: origin.x + textView.page.look.indent(row), y: line.minY), size: size)
    }
}

/// What the app gives a page (`CodeEditor.drawObjects`, `onLink`, `savePicture`, `takeFiles`, `steps`, `placeholder`).
struct PageUse {
    var draw: (([PageObject]) async -> [PageObject: PagePicture])?
    var open: ((String) -> Void)?
    var save: ((PageImage) async -> (address: String, name: String)?)?
    var files: (([URL]) -> Void)?, steps: PageSteps?, placeholder: String?
    /// ▶ beside a step (`PageSteps`), once there was one to show it by.
    var run: PageRun?
    /// Until the page has shown once with what it draws.
    var waits = true
}
