import AppKit
import DesignKit

/// The view of a text that's a field on a page of the app's (a task's notes): as high as its words, so it's the page
/// that scrolls. The room at its sides (`side`) is for the blocks' handles.
final class PageFieldView: NSView {
    static let side = Metrics.pageInset
    private let text: EditorTextView
    /// Called when the view comes into a window, as `EditorScrollView.onWindow` is.
    var onWindow: (() -> Void)?
    /// Called when the page around it turns light or dark: the field's colours are that page's.
    var onAppearance: (() -> Void)?

    init(_ text: EditorTextView) {
        self.text = text
        super.init(frame: .zero)
        addSubview(text)
        NotificationCenter.default.addObserver(
            self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: text)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: text.frame.height) }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        guard text.frame.width != size.width else { return }
        text.setFrameSize(NSSize(width: size.width, height: text.frame.height))
        text.fitField()
    }
    @objc private func resized() { invalidateIntrinsicContentSize() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearance?()
    }
}

extension EditorTextView {
    /// The view as high as its words are now. Without a scroll view nothing else asks for the layout to its end.
    func fitField() {
        guard page.isField, let lm = layoutManager, let tc = textContainer else { return }
        lm.ensureLayout(for: tc)
        // The words' own rectangle leaves out the room a line has over and under them. It's asked for first: with no
        // text, that's what lays the one line out.
        let words = lm.usedRect(for: tc).maxY, glyphs = lm.numberOfGlyphs
        let last = glyphs > 0 ? lm.lineFragmentRect(forGlyphAt: glyphs - 1, effectiveRange: nil).maxY : 0
        page.fieldHeight = max(last, lm.extraLineFragmentRect.maxY, words)
        if frame.height != page.fieldHeight { setFrameSize(frame.size) }
    }

    /// Grey words where there's nothing yet.
    func drawPlaceholder() {
        guard length == 0, let words = editor?.placeholder else { return }
        let look = page.look, font = look.font(.text), line = lineRect(at: 0)
        (words as NSString).draw(
            at: NSPoint(x: line.minX, y: line.midY - (PageLook.caret(font) / 2).rounded()),
            withAttributes: [.font: font, .foregroundColor: NSColor.placeholderTextColor])
    }
}

extension CodeEditor {
    /// Whether the text is a field on a page of the app's (`init(field:)`).
    public var isField: Bool { textView.page.isField }

    /// What an empty field says.
    public var placeholder: String? {
        get { pageUse.placeholder }
        set {
            pageUse.placeholder = newValue
            textView.needsDisplay = true
        }
    }

    /// Files dropped on the page or pasted that aren't pictures; without it they're no concern of the page's.
    public var takeFiles: (([URL]) -> Void)? {
        get { pageUse.files }
        set { pageUse.files = newValue }
    }

    /// A page of Markdown with no scroll view, line numbers or colours of its own: its look is the app's.
    public convenience init(field text: String, url: URL) {
        self.init(text: "", url: url)
        let field = PageFieldView(textView)
        field.onWindow = { [weak self] in self?.dressIfPending() }
        field.onAppearance = { [weak self] in self?.refreshAppearance() }
        self.field = field
        scroll.documentView = nil
        gutter = nil
        textView.page.isField = true
        // Its height is its words', so all of them are laid out.
        textView.layoutManager?.allowsNonContiguousLayout = false
        showsPage = true
        setText(text)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    /// What the app's page stands on, as the field's appearance has it: the greys of code and rules go by it, and
    /// tables and pictures are drawn on it.
    /// Limit: in a theme whose window is see-through they stand on the window's own colour.
    var fieldGround: NSColor {
        var ground = NSColor.cardGround
        // The view's: it hears of a new appearance before the text in it has it.
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            ground = NSColor.cardGround.usingColorSpace(.sRGB) ?? ground
        }
        return ground
    }

    /// The theme's colours, or in a field the app's own around it.
    var ownColors: Colors {
        var colors = Self.colors
        if isField {
            (colors.background, colors.text, colors.selection) = (.clear, .labelColor, .selectedTextBackgroundColor)
        }
        return colors
    }
}
