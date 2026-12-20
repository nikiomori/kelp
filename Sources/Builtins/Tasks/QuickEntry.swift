import AppKit
import Carbon.HIToolbox
import Core
import DesignKit
import EditorKit
import KelpKit
import WorkbenchKit

/// Quick Entry: ⌃⌥⌘T from any app writes a task down without bringing Kelp forward. One field, as Quick Open's and
/// the switcher's card (440 wide, the field's size), and where the line goes: the inbox of the project on screen
/// unless To says otherwise. Return writes it; ⌘Return writes it and shows it on its page; Escape closes and keeps
/// what was typed for next time. Several lines pasted in offer a group, one task a line, named with today's date until
/// the person names it; or one task of them all. The app keeps one (`app.part`).
@MainActor
final class QuickEntry: NSObject, NSTextFieldDelegate {
    private let app: AppModel
    private var panel: NSPanel?
    let field = NSTextField()
    private let to = NSPopUpButton()
    lazy var hotKey = GlobalHotKey(key: kVK_ANSI_T, signature: Self.signature) { [weak self] in self?.show(repo: nil) }
    /// The code the line is about, when it was written down with code selected in Kelp's editor: `path:line` in the
    /// project, said under the field and added to the line.
    private var code: String?
    private let from = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    /// Where each item of To sends the line: a project, and a heading of its list (nil: its inbox).
    private var places: [(repo: String, under: String?)] = []
    /// Shown for several lines: how many, and whether they make a group or one task.
    private let lines = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    lazy var kind = CapsuleSegments(
        labels: ["", String(localized: "One Task")], name: String(localized: "Make"), target: self,
        action: #selector(kindChosen))
    /// The group's name.
    let groupName = NSTextField()
    private lazy var grouping = NSStackView(views: [lines, kind])
    private lazy var naming = NSStackView(views: [
        NSTextField.label(String(localized: "Group"), font: .ui(TextSize.caption)), groupName
    ])
    private let hint = Keycaps()

    init(app: AppModel) { self.app = app }

    /// Shows the card, the line going to `repo`'s inbox unless the person picks another place.
    func show(repo: String?) {
        code = NSApp.isActive ? Self.codeHere(app) : nil
        let panel = self.panel ?? make()
        from.stringValue = code.map { "↪ " + $0 } ?? ""
        from.isHidden = code == nil
        fillPlaces(repo: repo ?? app.worktree(app.workbench.workspaceId)?.repoId)
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame, size = panel.frame.size
            panel.setFrameOrigin(
                NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - frame.height / 3 - size.height / 2))
        }
        panel.floatIn()   // as Quick Open comes and goes
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(field)
    }

    private func make() -> NSPanel {
        let panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: Metrics.switcherWidth, height: 96),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: true)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(kind)?.isHidden = true
        }
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.onEscape = { [weak self] in self?.panel?.floatAway() }   // what was typed stays for next time
        // The card's ground, as Quick Open has; the window casts the shadow.
        let ground = NSView()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.contentView = FloatingCard.ground(ground, radius: Metrics.radiusXL)

        let box = NSImageView(image: .symbol("square"))
        box.contentTintColor = .secondaryLabelColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .ui(TextSize.heading)
        field.placeholderString = String(localized: "New Task")
        field.delegate = self
        // A pasted list shows its lines, a few of them.
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.maximumNumberOfLines = 5
        field.setAccessibilityLabel(String(localized: "New Task"))
        let top = NSStackView(views: [box, field])
        top.spacing = Metrics.gap
        to.controlSize = .small
        to.font = .ui(TextSize.caption)
        hint.stringValue = String(localized: "↩ Save    ⌘↩ Save and Open")   // the keys on caps, as Quick Open's foot
        kind.controlSize = .small
        kind.selectedSegment = 0
        groupName.font = .ui(TextSize.caption)
        groupName.controlSize = .small
        groupName.setAccessibilityLabel(String(localized: "Group"))
        for row in [grouping, naming] {
            row.spacing = Metrics.gap
            row.isHidden = true
        }
        let foot = NSStackView(views: [
            NSTextField.label(String(localized: "To:"), font: .ui(TextSize.caption)), to, NSView(), hint
        ])
        foot.spacing = Metrics.gap
        from.lineBreakMode = .byTruncatingMiddle
        let stack = NSStackView(views: [top, from, grouping, naming, foot])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gapWide
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.sheetInset, left: Metrics.sheetInset, bottom: Metrics.inset, right: Metrics.sheetInset)
        for row in [top, naming, foot] {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Metrics.sheetInset).isActive = true
        }
        ground.pin(stack)
        self.panel = panel
        return panel
    }

    /// To's items: the project's list headings first (its inbox chosen), then the other projects' inboxes.
    private func fillPlaces(repo: String?) {
        to.removeAllItems()
        places = []
        let repos = app.repos.sorted { ($0.id == repo ? 0 : 1, $0.name) < ($1.id == repo ? 0 : 1, $1.name) }
        for (i, project) in repos.enumerated() {
            let headings =
                i == 0
                ? app.latest(TasksEvent.self, project.id)?.pages.first(where: { $0.isList == true })?.sections ?? []
                : []
            if headings.isEmpty {
                to.addItem(withTitle: "\(project.name) › \(String(localized: "Inbox"))")
                places.append((project.id, nil))
                to.lastItem?.tag = places.count - 1
            }
            for heading in headings {
                to.addItem(withTitle: "\(project.name) › \(heading)")
                places.append((project.id, heading == headings.first ? nil : heading))
                to.lastItem?.tag = places.count - 1
            }
            if i == 0, repos.count > 1 { to.menu?.addItem(.separator()) }
        }
        to.selectItem(at: 0)
    }

    /// The lines the field holds, one task each.
    var items: [String] { TaskLines.items([field.stringValue]) }
    /// True when the lines go as a group.
    var asGroup: Bool { items.count > 1 && kind.selectedSegment == 0 }

    func controlTextDidChange(_ note: Notification) {
        guard (note.object as? NSTextField) === field else { return }
        offerGroup()
    }
    @objc private func kindChosen() { offerGroup() }

    /// Several lines: how many, the group's name (today's date until it's given one), and the keys for each.
    func offerGroup() {
        let count = items.count, several = count > 1
        lines.stringValue = String(localized: "\(count) lines:")
        kind.setLabel(String(localized: "\(count) tasks in a group"), forSegment: 0)
        if groupName.stringValue.isEmpty { groupName.stringValue = TaskActions.today }
        let hidden = (grouping.isHidden, naming.isHidden)
        grouping.isHidden = !several
        naming.isHidden = !asGroup
        hint.stringValue =
            asGroup ? String(localized: "↩ Add    ⌘↩ Add and Open") : String(localized: "↩ Save    ⌘↩ Save and Open")
        guard hidden != (grouping.isHidden, naming.isHidden), let panel, let content = panel.contentView else { return }
        // The card grows down for the group's rows, its top staying where it is.
        let height = content.fittingSize.height, top = panel.frame.maxY
        panel.setFrame(
            NSRect(x: panel.frame.minX, y: top - height, width: panel.frame.width, height: height), display: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        save(andOpen: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
        return true
    }

    private func save(andOpen: Bool) {
        let words = items.joined(separator: " ")
        let picked = to.selectedItem?.tag ?? -1
        guard !words.isEmpty, places.indices.contains(picked) else { return NSSound.beep() }
        let place = places[picked], app = self.app, group = asGroup ? items : nil
        let name = groupName.stringValue.trimmingCharacters(in: .whitespaces)
        Task {
            let opened: TaskPeek.Target
            if let group {
                let made = TaskGroup(
                    repoId: place.repo, title: name.isEmpty ? groupName.placeholderString ?? "" : name, lines: group,
                    heading: TaskListNames.localized.title)
                guard let page = await app.call(made) else { return }
                opened = .group(page.path)
            } else {
                let text = code.map { "\(words) (`\($0)`)" } ?? words
                // Its inbox unless the place names a heading, as the person writes it.
                let add = TaskAdd(repoId: place.repo, under: place.under, text: text, names: .localized)
                guard let made = await app.call(add) else { return }
                opened = .task(TaskRow.id(made.path, made.task))
            }
            code = nil
            field.stringValue = ""
            groupName.stringValue = ""
            offerGroup()
            panel?.floatAway()
            if andOpen {
                NSApp.activate()
                app.workbench.bringToFront()
                app.workbench.open(TaskPageTab.uri(opened))
            }
        }
    }

    /// The selection in Kelp's focused editor as `path:line` in its project (or the line with the cursor).
    static func codeHere(_ app: AppModel) -> String? {
        guard let editor = CodeEditor.focused, let file = app.workbench.focusedContent?.fileURL?.path,
            let lines = editor.selectedLines ?? editor.cursor.map({ $0.line...$0.line })
        else { return nil }
        let root = app.worktree(app.workbench.workspaceId)?.path
        let path = root.map { Paths.inside(file, $0) ? String(file.dropFirst($0.count + 1)) : file } ?? file
        return lines.count > 1 ? "\(path):\(lines.lowerBound)-\(lines.upperBound)" : "\(path):\(lines.lowerBound)"
    }

    nonisolated static let signature = OSType(0x4B54534B)   // 'KTSK'
}

/// A panel that takes the keys without bringing Kelp forward, and closes on Escape.
private final class KeyPanel: NSPanel {
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}
