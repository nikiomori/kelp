import AppKit
import Core
import DesignKit
import KelpKit

/// What the branch chip opens. One thing is at size: where the branch stands against its upstream. Under it, in grey,
/// when it was fetched and its CI; then the commits a sync would move and the button that moves them, sized to its
/// word; then a line to commit what's changed. Everything bigger (staging, history, diffs) stays
/// in Source Control.
@MainActor
final class SyncPopover: NSViewController {
    static let width = Metrics.popoverWide, shown = 6   // as wide as the commit card, another popover of commits
    /// How far a link line and a text button reach past the words' edge, as the pad that greys in under the pointer.
    /// So their words keep to the same edge as every other line.
    static let bleed: CGFloat = 4
    static let captionAttributes: [NSAttributedString.Key: Any] =
        [.font: NSFont.ui(TextSize.caption, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor]

    let app: AppModel
    let wid: String
    weak var popover: NSPopover?

    let name = PointerButton(frame: .zero), state = NSTextField(wrappingLabelWithString: "")
    /// "fetched just now", and the newest CI run beside it (`showCI`).
    let fetched = NSTextField(labelWithString: ""), meta = NSStackView()
    /// Holds the primary button at the column's end.
    let action = NSStackView()
    /// Fetch is a button, so it is its own sign, the arrow down to a line, drawn as Source Control's header draws
    /// Pull and Push (`signed`): one arrow in both. The word alone said less than the sign, and read as Pull.
    lazy var fetch: IconButton = {
        let button = IconButton(nil, tip: String(localized: "Fetch from the remote")) { [weak self] in
            self?.sync([.fetch])
        }
        button.attributedTitle = .signed(
            "arrow.down.to.line", nil, size: TextSize.row, color: .secondaryLabelColor)
        button.imagePosition = .noImage
        return button
    }()
    lazy var primary = ClosureButton(title: "") { [weak self] in
        self.map { $0.publishes ? $0.publish() : $0.sync($0.primaryOps) }
    }
    lazy var commit = ClosureButton(title: String(localized: "Commit")) { [weak self] in self?.commitPressed() }
    let busy = Spinner.small(), note = NSTextField(wrappingLabelWithString: ""), status = NSStackView()
    let outgoing = NSStackView(), incoming = NSStackView(), ci = NSStackView(), files = NSStackView()
    /// Says when the commits behind the counts couldn't be read, with Try Again, under the button.
    lazy var failure = FailureBar { [weak self] in
        guard let self else { return }
        listKey = ""   // read again, though nothing moved
        update()
    }
    /// The folder whose git and CI the popover shows (a workspace shares its project's), the one the branch chip reads.
    var folder: String { app.gitKey(wid) }
    let changes = NSTextField(labelWithString: ""), stats = NSTextField(labelWithString: ""),
        message = NSTextField()
    let nothing = NSTextField(labelWithString: String(localized: "Nothing to commit"))
    let hint = NSTextField(labelWithString: String(localized: "↩ commit · ⌘↩ commit and push"))
    let field = NSStackView()
    let root = NSStackView()

    var unsynced: Unsynced?
    var listKey = ""
    var result: (text: String, failed: Bool, rejected: Bool)?
    var primaryOps: [GitRemoteOp.Step] = []
    /// Whether the primary button is Publish to GitHub, for a repository with no remote.
    var publishes = false
    var committing = false

    init(app: AppModel, worktree: String) {
        self.app = app
        wid = worktree
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: layout

    override func loadView() {
        name.padding = Self.bleed - Metrics.lineGap   // the cell draws its words 2 pt in
        name.imagePosition = .imageTrailing
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        name.target = self
        name.action = #selector(switchMenu)
        name.toolTip = String(localized: "Switch Branch")
        state.font = .ui(TextSize.heading)
        state.textColor = .labelColor
        // A sentence goes on to a second line when it must. Cut in its middle, it lost the upstream's name
        // ("ahead of origin/…in"), the one thing the line is there to say.
        state.isSelectable = false
        state.maximumNumberOfLines = 2
        state.preferredMaxLayoutWidth = Self.width
        fetched.font = .ui(TextSize.row)
        fetched.textColor = .secondaryLabelColor
        fetched.setContentCompressionResistancePriority(.required, for: .horizontal)
        meta.setViews([fetched], in: .leading)
        meta.spacing = 0
        let head = NSStackView()
        head.setViews([name], in: .leading)
        head.setViews([fetch], in: .trailing)
        // The sign's own edge is the words' edge, as a chevron's under it: its square greys in past them.
        // The square and the sign grow with Text size.
        head.edgeInsets.right = Self.bleed - (Metrics.iconButton - Metrics.iconTiny) / 2

        // The popover's one action, in the accent colour (macOS 26's primary tint, and the bezel colour before it),
        // sized to its word at the end of the commits it moves.
        NSButton.primary(primary)
        primary.controlSize = .regular   // a rounded rectangle, as Commit in the panel, because large is a capsule
        action.setViews([primary], in: .trailing)

        note.font = .ui(TextSize.row)
        note.maximumNumberOfLines = 4
        note.preferredMaxLayoutWidth = Self.width - 22
        status.setViews([busy, note], in: .top)
        status.spacing = 6
        status.alignment = .top

        for stack in [outgoing, incoming, ci, files] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 2
        }

        changes.font = .ui(TextSize.row)
        changes.textColor = .secondaryLabelColor
        let changeHead = NSStackView()
        changeHead.setViews([changes], in: .leading)
        changeHead.setViews([stats], in: .trailing)
        message.placeholderString = String(localized: "Commit message")
        message.delegate = self
        message.target = self
        message.action = #selector(commitPressed)
        field.setViews([message, commit], in: .leading)
        field.spacing = 8
        nothing.font = .ui(TextSize.row)
        nothing.textColor = .secondaryLabelColor
        hint.font = .ui(TextSize.caption)
        hint.textColor = .secondaryLabelColor   // shown only once there's a message, to say what the keys will do
        // When disabled, the button is its word alone (see showChanges), so there is one box, the field's, not two.
        // Its width stays put.
        commit.widthAnchor.constraint(equalToConstant: commit.fittingSize.width).isActive = true

        // The whole line is the link, its chevron too. It greys in under the pointer and springs when clicked.
        let footer = LinkRow(String(localized: "Open Source Control"), grey: true) { [weak self] in
            self?.app.workbench.showPanel("git.changes")
            self?.popover?.performClose(nil)
        }

        let rules = (rule(), rule())
        root.orientation = .vertical
        // Every line is centred and as wide as its words, or as wide plus its pad on each side, so there is one left
        // edge.
        root.alignment = .centerX
        root.spacing = 8
        let side = Metrics.inset - Self.bleed
        root.edgeInsets = NSEdgeInsets(top: Metrics.inset, left: side, bottom: Metrics.gapWide, right: side)
        root.setViews(
            [
                head, state, meta, ci, status, outgoing, incoming, action, failure, rules.0, changeHead, files, field,
                nothing, hint, rules.1, footer
            ], in: .top)
        // One rhythm: 12 between parts, and 4 from a part's caption (or the standing line) to its rows.
        let gaps: [(NSView, CGFloat)] = [
            (head, Metrics.lineGap), (state, Metrics.lineGap), (meta, 12), (ci, 12), (status, 12), (outgoing, 12),
            (incoming, 12), (action, 12), (failure, 12), (rules.0, 12), (changeHead, 4), (files, 8), (field, 12),
            (hint, 12), (rules.1, 4)
        ]
        for (part, gap) in gaps {
            root.setCustomSpacing(gap, after: part)
        }
        failure.edgeInsets = NSEdgeInsets()   // its words keep to the popover's edge, as every other line
        for part in [state, meta, status, action, failure, outgoing, incoming, changeHead, files, field, nothing, hint]
            as [NSView]
        {
            part.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        }
        // Said outright: the stack's own insets give way, and its words came 8 pt from the edge.
        root.widthAnchor.constraint(equalToConstant: Self.width + 2 * Metrics.inset).isActive = true
        for part in [head, footer] as [NSView] {
            part.widthAnchor.constraint(equalToConstant: Self.width + 2 * Self.bleed).isActive = true
        }
        ci.alignment = .centerX   // the pads of its runs reach past the words' edge

        // The card's ground is every card's (`KelpCard`). A background of its own under it made this the one popover
        // of another colour.
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        track(owner: self) { [app, wid] in
            let folder = app.gitKey(wid)
            return Values(
                app.latest(GitEvent.self, folder), GitSync.state(app).running[wid], app.latest(CIEvent.self, folder),
                app.settings[SettingKeys.ciPopover])
        } changed: { [weak self] _ in
            self?.update()
        }
        // A background fetch that fails says why on the line; one that works moves its time.
        track(owner: self) { [app, wid] in
            Values(BackgroundFetch.of(app).trouble(wid), BackgroundFetch.of(app).fetches)
        } changed: { [weak self] _ in
            self?.listKey = ""
            self?.update()
        }
    }

    /// The popover opens for a pull or a push, not for typing, so the commit field waits for a click. The popover's
    /// window is made key, though, because in a window that isn't key the primary button is grey and reads as off.
    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeKey()
        view.window?.makeFirstResponder(nil)
    }

    private func rule() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        return line
    }

    func label(_ text: String, size: CGFloat = TextSize.row, secondary: Bool = true) -> NSTextField {
        NSTextField.label(
            text, font: .ui(size), color: secondary ? .secondaryLabelColor : .labelColor, truncation: .byClipping)
    }

}

/// A line that is a link to somewhere else ("Open Source Control ›"): words on the left and a chevron on the right,
/// with the whole line one target that answers the pointer (`PointerControl`).
@MainActor
final class LinkRow: PointerControl {
    convenience init(_ title: String, grey: Bool = false, action: @escaping () -> Void) {
        let label = NSTextField(labelWithString: title)
        label.font = .ui(TextSize.row)   // a popover's text, as every line over it
        if grey { label.textColor = .secondaryLabelColor }
        self.init([label, NSView()], said: title, action: action)
    }
    /// Lays out `views` along the row, then the chevron. `said` is what VoiceOver reads for the row.
    init(_ views: [NSView], said: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        onClick = action
        layer?.cornerRadius = Metrics.radiusSM
        let chevron = NSImageView(image: .symbol("chevron.right", ""))
        chevron.contentTintColor = .secondaryLabelColor   // a chevron is a control's mark, never tertiary
        let row = NSStackView(views: views + [chevron])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        pin(row)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(said)
    }
    required init?(coder: NSCoder) { fatalError() }
    // The row is one click target, its label included.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
}

/// A commit to push or pull: its subject and when it was made (or who made it). Under the pointer the hash takes that
/// place, in the same font and room (as wide as the wider of the two), so the subject doesn't move; the tooltip has
/// both and the whole subject.
@MainActor
final class CommitRow: NSStackView {
    private let trailing: NSTextField, rest: String, commitHash: String

    init(subject: String, hash: String, trailing rest: String) {
        let words = NSTextField(labelWithString: subject)
        words.font = .ui(TextSize.row)
        words.lineBreakMode = .byTruncatingTail
        words.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        let field = NSTextField(labelWithString: rest)
        field.textColor = .secondaryLabelColor
        field.font = .uiDigits(TextSize.caption)
        field.alignment = .right
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        let room = [hash, rest].map { text in
            field.stringValue = text
            return field.fittingSize.width
        }
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: room.max() ?? 0).isActive = true
        trailing = field
        self.rest = rest
        commitHash = hash
        super.init(frame: .zero)
        setViews([words], in: .leading)
        setViews([trailing], in: .trailing)   // when (or who) stands in a column at the edge, as in the graph
        spacing = 8
        toolTip = "\(hash) · \(rest)\n\(subject)"
        show(hovering: false)
        trackPointer(.activeAlways)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Under the pointer the hash takes the time's place, the one fading into the other.
    func show(hovering: Bool) {
        let text = hovering ? commitHash : rest
        guard text != trailing.stringValue else { return }
        if window != nil { trailing.crossfade() }
        trailing.stringValue = text
    }
    override func mouseEntered(with event: NSEvent) { show(hovering: true) }
    override func mouseExited(with event: NSEvent) { show(hovering: false) }
}
