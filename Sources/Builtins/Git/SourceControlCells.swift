// Source Control's rows: a section's header, a changed file, a note. Each is made once and shown again for the row
// the outline hands it (`show`).
import AppKit
import Core
import DesignKit
import KelpKit

/// A row's inline actions (`HoverActions`), shown under the pointer only, where they take their room: at rest the row's
/// words have it all, because in a narrow panel three buttons' room left a file's name four letters. A reused row
/// shows another file's actions, so the buttons run what the row shows now, and are made again only when the buttons
/// themselves differ. None is made before one shows: few of the rows that scroll by are pointed at.
@MainActor
private final class RowActions: HoverActions {
    private var actions: [RowAction] = []
    /// Whether a spinner stands in the first one's place.
    var busy = false { didSet { (arrangedSubviews.first as? IconButton)?.busy = busy } }
    /// Shows the actions while the pointer is on the row, and gives their room back when it goes. Those that stay are
    /// there without it.
    func show(hovering on: Bool) {
        let some = actions.contains { on || $0.stays }
        if some, shown, window != nil { crossfade() }   // the others come and go beside one that stays
        if some, arrangedSubviews.isEmpty { makeButtons() }
        for (button, action) in zip(arrangedSubviews, actions) { button.isHidden = !on && !action.stays }
        shown = some
        isHidden = !some
    }
    /// The row is another's now. `show(hovering:)` follows.
    func take(_ new: [RowAction]) {
        defer { actions = new }
        guard new.map(\.symbol) != actions.map(\.symbol) || new.map(\.title) != actions.map(\.title) else { return }
        arrangedSubviews.forEach { $0.removeFromSuperview() }
    }
    private func makeButtons() {
        for index in actions.indices {
            // The button greys in under the pointer and dips when pressed.
            let button = IconButton(.symbol(actions[index].symbol), tip: actions[index].title) { [weak self] in
                self?.actions[index].run()
            }
            button.size = .row
            addArrangedSubview(button)
        }
        (arrangedSubviews.first as? IconButton)?.busy = busy
    }
}

/// Lays `views` out in a row across `cell`, centred on it, and returns the row's leading and trailing constraints.
@MainActor @discardableResult
private func pinRow(
    _ cell: NSView, _ views: [NSView], leading: CGFloat
) -> (lead: NSLayoutConstraint, trail: NSLayoutConstraint) {
    let row = NSStackView(views: views)
    row.spacing = Metrics.gap
    row.alignment = .centerY
    row.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(row)
    let lead = row.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading)
    let trail = row.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -Metrics.inset)
    NSLayoutConstraint.activate([lead, trail, row.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
    return (lead, trail)
}

/// A section's header row: a `SectionHeading` with hover actions and a note at its end. Its views are made once, and
/// `show` sets everything it shows, because the outline hands a row it set aside to another section.
final class SectionCell: NSTableCellView, Hoverable {
    static let id = NSUserInterfaceItemIdentifier("scm.section")
    /// Where the section's rows start past the inset: under its title, after the chevron.
    static let indent: CGFloat = 16
    private let actions = RowActions()
    private let detailField = NSTextField(labelWithString: "")
    private let heading: SectionHeading
    private var shown = (title: "", count: Int?.none), open = true, hasDetail = false
    /// Whether the section is open. Setting it turns the chevron from what it showed.
    var expanded: Bool {
        get { open }
        set {
            let was = open
            open = newValue
            heading.show(shown.title, count: shown.count, open: newValue)
            if newValue != was { heading.turn() }
        }
    }
    /// Turns the chevron from where it pointed, for a cell just rebuilt after a click folded or opened its section.
    func turn() { heading.turn() }
    /// What VoiceOver's press does: folds or opens the section, as a click on its row does. A cell without it (the
    /// graph's header, which speaks for itself) isn't an element of its own. The cell speaks, not the heading in it.
    var onPress: (() -> Void)?
    override func isAccessibilityElement() -> Bool { onPress != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { shown.title }
    override func accessibilityHelp() -> String? {
        open ? String(localized: "Collapse") : String(localized: "Expand")
    }
    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        onPress()
        return true
    }
    init() {
        // In a narrow panel the line counts give way before the section's name.
        detailField.lineBreakMode = .byTruncatingTail
        detailField.setContentCompressionResistancePriority(.init(240), for: .horizontal)
        heading = SectionHeading("", open: true, trailing: [actions, detailField])
        heading.setAccessibilityElement(false)
        super.init(frame: .zero)
        identifier = Self.id
        pin(heading)
    }
    convenience init(title: String, count: Int?, expanded: Bool, actions rowActions: [RowAction]) {
        self.init()
        show(title: title, count: count, expanded: expanded, actions: rowActions)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Sets again everything a section's row shows, so nothing of the section it showed before stays.
    func show(
        title: String, count: Int?, expanded: Bool, actions rowActions: [RowAction], detail: NSAttributedString? = nil
    ) {
        shown = (title, count)
        open = expanded
        heading.show(title, count: count, open: expanded)
        detailField.attributedStringValue = detail ?? NSAttributedString()
        hasDetail = detail != nil
        actions.take(rowActions)
        busy = false
        hovering = false
        showActions(false)
        toolTip = nil
    }
    func setHover(_ on: Bool) {
        hovering = on
        guard !busy else { return }
        showActions(on)
    }
    /// Under the pointer the actions take the place of the counts ("+120 −30"), which have the room at rest. Ending on
    /// its actions, the row ends them at a bar's inset, as a list row's do; words end at the panel's.
    private func showActions(_ on: Bool) {
        actions.show(hovering: on)
        detailField.isHidden = !hasDetail || !actions.isHidden
        heading.trailingInset = actions.isHidden ? Metrics.inset : Metrics.insetTrailing
    }
    private var hovering = false
    /// True while the section's first action is at work (the graph's Refresh). A spinner takes its place, and stays
    /// when the pointer goes.
    var busy = false {
        didSet {
            guard busy != oldValue else { return }
            actions.busy = busy
            if !busy, !hovering { setHover(false) } else { showActions(true) }
        }
    }
}

/// A changed file's row, in the changes or under a commit of the graph. Its views are made once, and `show` sets
/// everything it shows, because the outline hands a row it set aside to another file.
final class FileCell: NSTableCellView, Hoverable {
    static let id = NSUserInterfaceItemIdentifier("scm.file")
    private let actions = RowActions()
    private(set) var path = ""
    private let icon = NSImageView(), mark = NSImageView()
    private let name = NSTextField(labelWithString: ""), dir = NSTextField(labelWithString: "")
    private let letterField = GitLetter(), number = NSTextField(labelWithString: "")
    /// "+90 −30", in a list that has the room (a commit's files on the Git page).
    private let lines = NSTextField(labelWithString: "")
    private var leading: NSLayoutConstraint?
    /// Under a commit, the lanes below it, which run on through its files as in VS Code.
    private var lanes: GraphView?

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        icon.imageScaling = .scaleProportionallyDown
        icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        icon.heightAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
        name.font = .ui(TextSize.row)
        name.lineBreakMode = .byTruncatingMiddle   // as Finder cuts a name, so its extension stays
        dir.font = .ui(TextSize.caption)
        dir.textColor = .secondaryLabelColor
        dir.lineBreakMode = .byTruncatingHead
        dir.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        name.setContentCompressionResistancePriority(.init(400), for: .horizontal)
        mark.symbolConfiguration = .chrome(Metrics.iconTiny)
        mark.contentTintColor = .secondaryLabelColor   // grey, so it isn't read as the orange M beside it
        number.font = .uiDigits(TextSize.micro, weight: .semibold)
        number.textColor = .secondaryLabelColor
        let line: [NSView] = [icon, name, dir, NSView(), actions, mark, number, lines, letterField]
        leading = pinRow(self, line, leading: Metrics.inset).lead
    }
    required init?(coder: NSCoder) { fatalError() }

    /// `shared` holds the branches of other folders of the project that change this file too
    /// (`AppModel.sharedFiles`). `through` holds, under a commit, the lines that run on past it and the graph's width.
    func show(
        _ fileChange: FileChange, icon image: NSImage, letter: (String, NSColor), indent: CGFloat,
        actions rowActions: [RowAction],
        shared: [String] = [], commit: Int? = nil, through: (lines: [GraphLine], width: CGFloat)? = nil,
        inside repo: String? = nil, lines counted: NSAttributedString? = nil
    ) {
        alphaValue = 1   // a discarded file's row was faded out (`fadeRows`)
        path = fileChange.path
        actions.take(rowActions)
        setHover(false)
        icon.image = image
        let fileName = (fileChange.path as NSString).lastPathComponent
        if letter.0 == "D" {
            // Styled text drops the field's line break mode: without its own, a deleted file's name wrapped in the row.
            let middle = NSMutableParagraphStyle()
            middle.lineBreakMode = .byTruncatingMiddle
            name.attributedStringValue = NSAttributedString(
                string: fileName,
                attributes: [.strikethroughStyle: 1, .font: NSFont.ui(TextSize.row), .paragraphStyle: middle])
        } else {
            name.stringValue = fileName
        }
        let folder = (fileChange.path as NSString).deletingLastPathComponent
        dir.stringValue = repo.map { String(folder.dropFirst($0.count + 1)) } ?? folder
        letterField.letter = letter.0
        let tip = shared.isEmpty ? nil : String(localized: "Also changed on \(shared.joined(separator: ", "))")
        // The merge mark goes before the letter, where the eye checks a file's state.
        mark.image = tip.map { .symbol("arrow.triangle.merge", $0) }
        mark.isHidden = tip == nil
        // The number of the plan's commit the file goes into, the same number as on its card over the button.
        number.stringValue = commit.map(String.init) ?? ""
        number.isHidden = commit == nil
        number.toolTip = commit.map { String(localized: "In commit \($0) of the plan") }
        lines.attributedStringValue = counted ?? NSAttributedString()
        lines.isHidden = counted == nil
        leading?.constant = indent + Metrics.inset
        toolTip = [fileChange.path, tip].compactMap { $0 }.joined(separator: "\n")
        showLanes(through)
    }

    private func showLanes(_ through: (lines: [GraphLine], width: CGFloat)?) {
        guard let through else {
            lanes?.isHidden = true
            return
        }
        let graph = lanes ?? GraphView()
        if lanes == nil {
            graph.autoresizingMask = [.height]
            addSubview(graph)
            lanes = graph
        }
        graph.isHidden = false
        graph.through = through.lines
        graph.frame = NSRect(x: GraphView.leading, y: 0, width: through.width, height: max(bounds.height, 22))
        graph.needsDisplay = true
    }
    /// Under the pointer the row's actions come in where its folder was.
    func setHover(_ on: Bool) {
        actions.show(hovering: on)
        dir.isHidden = !actions.isHidden
    }
}

final class NoteCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("scm.note")
    private let field = NSTextField.label("", font: .ui(TextSize.row), color: .secondaryLabelColor)
    init() {
        super.init(frame: .zero)
        identifier = Self.id
        pinRow(self, [field], leading: Metrics.inset + SectionCell.indent)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ text: String) { field.stringValue = text }
}
