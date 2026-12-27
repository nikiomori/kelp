import AppKit

/// A button named in words in a bar inside the window (a tab's toolbar, the bar over a file, a diff's hunk line): the
/// quiet grey plate, darker under the pointer. It is one look for them all. A sheet, Settings and an empty state keep
/// the system's push button, and only the window's own bar has capsules.
public final class TextButton: PointerButton {
    public init(_ title: String, target: AnyObject? = nil, action: Selector? = nil) {
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        font = .ui(TextSize.row)
        padding = Metrics.gap
        restFill = .fillRest
        setContentHuggingPriority(.required, for: .horizontal)
        heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.iconButton)).isActive = true
    }
    public convenience init(_ title: String, onClick: @escaping () -> Void) {
        self.init(title)
        self.onClick = onClick
    }
    /// A button with its glyph before its words (Merge, Fix with Agent, Files on a pull request's tab), the glyph at a
    /// row's mark size so it stands as tall as the words.
    public convenience init(_ title: String, symbol: String, onClick: @escaping () -> Void) {
        self.init(title, onClick: onClick)
        image = .symbol(symbol, size: Metrics.iconSmall)
        symbolConfiguration = .chrome(Metrics.iconSmall)
        imagePosition = .imageLeading
        imageHugsTitle = true
    }
    required public init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Its glyph alone, where there's no room for the words.
    public var isGlyph = false { didSet { placeGlyph() } }
    /// AppKit lays a title set later over the glyph. Without one the glyph stands alone.
    override public var title: String { didSet { if image != nil { placeGlyph() } } }
    private func placeGlyph() { imagePosition = isGlyph || title.isEmpty ? .imageOnly : .imageLeading }
    /// How wide it is with its words, and as its glyph alone, whichever of them shows.
    public var widths: (words: CGFloat, glyph: CGFloat) {
        let glyph = (image?.size.width ?? 0) + 2 * padding
        return (glyph + Metrics.gapTight + attributedTitle.size().width.rounded(.up), glyph)
    }

    /// The bar's one main action (Commit, Run, Merge): the same plate in the accent, its words and glyph white, so it
    /// stands as tall and as round as the buttons beside it.
    public var isMain = false {
        didSet {
            restFill = isMain ? .themeAccent : .fillRest
            contentTintColor = isMain ? .white : nil
            showWords()
        }
    }

    /// A button that opens a menu (Merge's three ways): a small chevron after its words, in their colour.
    public var pullsDown = false { didSet { showWords() } }
    override public var isEnabled: Bool { didSet { showWords() } }
    /// The words before the chevron.
    public lazy var words = title { didSet { showWords() } }
    private func showWords() {
        guard pullsDown else { return }
        let color: NSColor = !isEnabled ? .tertiaryLabelColor : isMain ? .white : .labelColor
        let text = NSMutableAttributedString(
            string: words + " ", attributes: [.font: font ?? .ui(TextSize.row), .foregroundColor: color])
        text.append(.signed("chevron.down", nil, size: TextSize.caption, color: color))
        attributedTitle = text
    }
}
