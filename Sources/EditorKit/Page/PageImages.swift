import AppKit
import Markdown
import UniformTypeIdentifiers

/// A picture to put on a page: a file, one that was copied (a screenshot), or one still to be chosen.
public enum PageImage: Equatable, Sendable {
    case file(URL), data(Data), choose
}

/// Pictures pasted, dropped or chosen: the app saves each beside the file, and the page gets a paragraph with it.
extension EditorTextView {
    /// Saves the pictures and puts them in: before the row `at`, or at the caret.
    func addPictures(_ images: [PageImage], before at: Int? = nil) {
        guard let save = editor?.savePicture else { return }
        Task { [weak self] in
            var at = at
            for image in images {
                guard let saved = await save(image), let self, page.isOn else { continue }
                if let row = at, row <= page.map.rows.count {
                    make(writer.insertPicture(saved.address, name: saved.name, before: row))
                    at = row + 1
                } else {
                    make(writer.addPicture(saved.address, name: saved.name, at: NSMaxRange(selectedRange())))
                }
            }
        }
    }

    /// The files on a pasteboard, for an app that keeps those that aren't pictures (`CodeEditor.takeFiles`).
    func files(on board: NSPasteboard) -> [URL] {
        guard editor?.takeFiles != nil else { return [] }
        return board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// The pictures on a pasteboard: files, or a picture with no words beside it. A browser puts its address there too.
    func pictures(on board: NSPasteboard) -> [PageImage] {
        guard isEditable, editor?.savePicture != nil else { return [] }
        let only: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]
        ]
        if let files = board.readObjects(forClasses: [NSURL.self], options: only) as? [URL], !files.isEmpty {
            return files.map(PageImage.file)
        }
        if let words = board.string(forType: .string), Self.address(words) == nil { return [] }
        if let png = board.data(forType: .png) { return [.data(png)] }
        guard board.availableType(from: [.tiff]) != nil, let tiff = board.data(forType: .tiff),
            let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return [] }
        return [.data(png)]
    }

    // MARK: Dropping

    public override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + (page.isOn ? [.fileURL, .png, .tiff] : [])
    }

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        takesDrop(sender) || takesFiles(sender) ? .copy : super.draggingEntered(sender)
    }
    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        takesDrop(sender) || takesFiles(sender) ? .copy : super.draggingUpdated(sender)
    }
    public override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        landing = nil
        super.draggingExited(sender)
    }
    public override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        takesDrop(sender) || takesFiles(sender) || super.prepareForDragOperation(sender)
    }
    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard takesDrop(sender) else {
            guard takesFiles(sender) else { return super.performDragOperation(sender) }
            editor?.takeFiles?(files(on: sender.draggingPasteboard))
            return true
        }
        let place = landing?.place?.row
        landing = nil
        addPictures(pictures(on: sender.draggingPasteboard), before: place)
        window?.makeFirstResponder(self)
        return true
    }
    public override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        if !page.isOn { super.concludeDragOperation(sender) }
    }

    /// Whether a drag carries other files the app keeps with the page.
    private func takesFiles(_ sender: any NSDraggingInfo) -> Bool {
        page.isOn && !files(on: sender.draggingPasteboard).isEmpty
    }

    /// Whether a drag carries pictures for the page; then a line shows where they'd land.
    private func takesDrop(_ sender: any NSDraggingInfo) -> Bool {
        // Read once: a picture is turned into a PNG for it, and this is asked at each move.
        guard page.isOn, landing != nil || !pictures(on: sender.draggingPasteboard).isEmpty else { return false }
        let at = convert(sender.draggingLocation, from: nil)
        landing = PageLanding(place: nearest(writer.landings(), to: at.y).map { ($0.row, nil) })
        return true
    }
}
