import AppKit
import DesignKit
import EditorKit
import KelpKit

/// An SVG shown as the picture it draws. Picture and Text in the status bar switch to its text and back, as a CSV has
/// Table and Text. The picture is made of the text in the editor, so it follows what an agent writes and what was typed
/// there, saved or not.
@MainActor
final class SVGPicture: NSObject {
    let view = NSView()
    /// Picture or Text, for the tab's status bar.
    let modes = CapsuleSegments(
        labels: [String(localized: "Picture"), String(localized: "Text")], name: String(localized: "Show As"))
    private(set) var picture: PicturePreview?
    /// The picture on its way, drawn off the main thread (tests wait for it).
    private(set) var drawing: Task<Void, Never>?
    private let editor: CodeEditor, url: URL, app: AppModel, bar: EditorStatusBar
    /// What is in `view`: the picture, the text, or the words that there is no picture.
    private var shown = NSView()
    private lazy var missing = FileTab.message(String(localized: "This picture can’t be shown."))
    /// Whether the user has used the switch.
    private var isChosen = false
    /// Set when the tab was focused before its picture was drawn, which then takes the keys.
    private var focusWhenDrawn = false
    private let wait = LoadingView()

    /// Whether the file at `path` is an SVG, by its name.
    static func shows(_ path: String) -> Bool { (path as NSString).pathExtension.lowercased() == "svg" }

    init(editor: CodeEditor, url: URL, bar: EditorStatusBar, app: AppModel) {
        (self.editor, self.url, self.bar, self.app) = (editor, url, bar, app)
        super.init()
        modes.selectedSegment = 0
        modes.target = self
        modes.action = #selector(modeChosen)
        bar.show(modes: modes)
        bar.editing = false   // it opens as a picture
        wait.place(in: view)
        wait.wait(String(localized: "Reading the file…"))
        draw()
    }

    /// The view shown instead of the text, nil while the text is.
    var preview: NSView? { modes.selectedSegment == 0 ? shown : nil }

    func focus() {
        if preview == nil {
            editor.focus()
        } else if let picture, shown === picture {
            view.window?.makeFirstResponder(picture.keys)
        } else {
            focusWhenDrawn = !isChosen
        }
    }

    @objc func modeChosen() {
        isChosen = true
        if preview != nil { draw() } else { showText() }
    }

    func showText() {
        drawing?.cancel()
        wait.show(nil)
        modes.selectedSegment = 1
        bar.show(facts: [])
        bar.show(actions: [])
        bar.editing = true
        put(editor.view)
    }

    // MARK: the picture

    /// The file's text changed: drawn again, unless the picture isn't shown (it is drawn when it is).
    func changed() {
        if preview != nil { draw() }
    }

    private func draw() {
        drawing?.cancel()
        let text = editor.text
        drawing = Task { [weak self] in
            let (image, bytes) = await Task.detached { (Self.image(text), Data(text.utf8)) }.value
            if !Task.isCancelled { self?.take(image, bytes) }
        }
    }

    /// The picture `text` draws. Nil when it isn't a whole SVG, and when it names no size, as it would show as nothing.
    nonisolated static func image(_ text: String) -> NSImage? {
        // The first line may name the encoding the file is kept in. Here it is read as UTF-8 whatever that is.
        let head = text.range(of: #"^[^<]*<\?xml[^>]*>"#, options: .regularExpression)
        guard let image = NSImage(data: Data(text[(head?.upperBound ?? text.startIndex)...].utf8)),
            image.size.width > 0, image.size.height > 0
        else { return nil }
        return image
    }

    private func take(_ image: NSImage?, _ bytes: Data) {
        wait.show(nil)
        guard let image else {
            if let picture, shown === picture { return }   // half written: the last whole one stays until the next
            guard isChosen else { return showText() }   // its text says more than an empty tab
            bar.editing = false
            return put(missing)
        }
        let drawn = picture ?? PicturePreview(ImagePreview(image: image, url: url), app: app, checkered: true)
        picture = drawn
        drawn.showAgain(image, bytes: bytes)
        bar.editing = false
        drawn.fill(bar)
        put(drawn)
    }

    /// Shows `next`, which takes the keys when what it replaces had them.
    private func put(_ next: NSView) {
        guard shown !== next else { return }
        let hadKeys = (view.window?.firstResponder as? NSView)?.isDescendant(of: view) == true
        shown.removeFromSuperview()
        shown = next
        view.pin(next)
        guard hadKeys || focusWhenDrawn else { return }
        focusWhenDrawn = false
        focus()
    }
}
