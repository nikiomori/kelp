import AppKit
import Core
import DesignKit
import KelpKit

/// The cells of a task's row in the table (`TaskTable`), one a column.
@MainActor
enum TaskTableCells {
    static func cell(_ column: TaskTable.Column, _ row: TaskRow, model: TasksModel) -> NSView {
        let app = model.app, pages = app.latest(TasksEvent.self, row.repo)?.pages ?? []
        let grown = row.grown(in: pages)
        switch column {
        case .name: return TaskNameCell(app, row)
        case .status:
            let status = row.status(inPR: model.inPR(row))
            let color: NSColor =
                status.needsYou ? .textOrange : status == .failed ? .textRed : .secondaryLabelColor
            return padded(NSTextField.label(status.word, font: .ui(TextSize.caption), color: color))
        case .agent:
            let chats = (row.task.chats ?? []).compactMap(app.session)
            // The chat that matters most: one that asks, then fails, then works; the newest otherwise.
            guard let chat = chats.max(by: { TaskWork.of([$0]) < TaskWork.of([$1]) }) ?? chats.last else {
                return NSView()
            }
            let face = NSImageView(image: app.catalog.icon(chat.agent, size: Metrics.iconSmall) ?? NSImage())
            let mark = StatusMark(.row)
            mark.status = chat.status
            mark.follow(chat)
            let stack = NSStackView(views: [face, mark])
            stack.spacing = Metrics.gapTight
            stack.setAccessibilityLabel(app.catalog.name(chat.agent))
            return padded(stack)
        case .files:
            let count = grown?.files?.count ?? 0
            return padded(
                NSTextField.label(
                    count == 0 ? "" : count.formatted(), font: .uiDigits(TextSize.caption),
                    color: .secondaryLabelColor))
        case .edited: return TaskEditedCell(app, row, edited: row.edited(grown: grown))
        }
    }

    /// `view` in its column, centred on the row's height, in from the column's side.
    static func padded(_ view: NSView) -> NSView {
        let cell = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: Metrics.gapWide),
            view.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
            view.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}

/// The task's box and its words, on one line: the box is the person's (done, or given up with ⌥; a proposal's box
/// takes it), and closed words are grey, cancelled ones struck through.
@MainActor
final class TaskNameCell: NSView {
    private let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let app: AppModel, row: TaskRow

    init(_ app: AppModel, _ row: TaskRow) {
        self.app = app
        self.row = row
        super.init(frame: .zero)
        let task = row.task
        box.target = self
        box.action = #selector(boxed)
        box.allowsMixedState = true
        box.state = task.state == .done ? .on : task.state == .cancelled ? .mixed : .off
        box.alphaValue = task.proposed == true ? Metrics.unavailable : 1
        box.toolTip =
            task.proposed == true
            ? String(localized: "Take the agent’s proposal") : String(localized: "Done (⌥: cancel)")
        var attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: task.state == .open ? NSColor.labelColor : .tertiaryLabelColor,
            .font: NSFont.ui(TextSize.row), .paragraphStyle: NSParagraphStyle.truncatingTail
        ]
        if task.state == .cancelled { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let name = NSTextField.label("", font: .ui(TextSize.row))
        name.attributedStringValue = NSAttributedString(string: task.title, attributes: attributes)
        name.cell?.wraps = false
        name.maximumNumberOfLines = 1
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let line = NSStackView(views: [box, name])
        line.spacing = Metrics.gap
        line.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.gap)
        pin(line)
        setAccessibilityElement(true)
        setAccessibilityRole(.row)
        setAccessibilityLabel(task.title)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func boxed() {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true { return TaskActions.set(app, row, .cancelled) }
        TaskActions.toggle(app, row)
    }
}

/// When the task last changed, which gives way under the pointer to ▶ (do it with the last agent) and ⋯ (its menu),
/// as a row's actions do (`HoverActions`). ▶ shows only while no agent works on the task.
@MainActor
final class TaskEditedCell: NSView, Hoverable {
    private let time: NSTextField
    private let actions: HoverActions

    init(_ app: AppModel, _ row: TaskRow, edited: Double?) {
        time = NSTextField.label(
            shortAgo(edited.map(Date.init(timeIntervalSince1970:))), font: .uiDigits(TextSize.caption),
            color: .secondaryLabelColor)
        let last = app.catalog.name(TaskActions.lastAgent(app))
        let run = IconButton(.symbol("play.fill"), tip: String(localized: "Do with \(last)")) {
            TaskActions.run(app, row)
        }
        let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) {}
        more.onClick = { [weak more] in
            let menu = NSMenu()
            TaskActions.fill(menu, app, row)
            more?.popUpMenuBelow(menu)
        }
        let idle = row.work == .none || row.work == .review
        run.isHidden = !(row.task.state == .open && row.task.proposed != true && idle)
        actions = HoverActions([run, more])
        actions.spacing = Metrics.iconGap
        super.init(frame: .zero)
        for view in [time, actions] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            time.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.gapWide),
            time.centerYAnchor.constraint(equalTo: centerYAnchor),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.insetTrailing),
            actions.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func setHover(_ on: Bool) {
        actions.shown = on
        time.isHidden = on
    }
}

/// A group's heading in the table: its chevron, its name and how many of its tasks are open, its files, and for a
/// group an agent proposed, Take All and the line that says who proposed it with what.
@MainActor
final class TaskHeading: NSView {
    private let heading: SectionHeading

    init(_ app: AppModel, _ section: TaskTable.Section, open: Bool) {
        var trailing: [NSView] = []
        let files = section.page?.files?.count ?? 0
        if files > 0 {
            trailing.append(
                NSTextField.label(
                    String(localized: "\(files) files"), font: .ui(TextSize.caption), color: .secondaryLabelColor))
        }
        let proposals = section.proposals
        if !proposals.isEmpty {
            trailing.append(TextButton(String(localized: "Take All")) { TaskActions.take(app, proposals) })
        }
        if section.page != nil {
            let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) {}
            more.onClick = { [weak more] in
                let menu = NSMenu()
                TaskActions.fill(menu, app, section)
                more?.popUpMenuBelow(menu)
            }
            trailing.append(more)
        }
        heading = SectionHeading(section.title, count: section.open, open: open, trailing: trailing)
        super.init(frame: .zero)
        guard let first = proposals.first else {
            pin(heading)
            return
        }
        // Who proposed the group, and what came with it: its notes and its files.
        let agent =
            first.task.by.flatMap(app.session)?.agent.map { app.catalog.name($0) } ?? String(localized: "an agent")
        let notes = section.page?.notes == nil ? [] : [String(localized: "notes")]
        let line = NSTextField.label(
            ([String(localized: "Proposed by \(agent)")] + notes + (section.page?.files ?? [])).joined(
                separator: " · "),
            font: .ui(TextSize.caption), color: .secondaryLabelColor)
        line.lineBreakMode = .byTruncatingTail
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [heading, line])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        heading.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.rowSection)).isActive = true
        heading.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        line.leadingAnchor.constraint(
            equalTo: stack.leadingAnchor, constant: heading.leadingInset + SectionHeading.chevronWidth + Metrics.gap
        ).isActive = true
        pin(stack)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Whether `point` (in this view) is on the chevron, which folds the group while the name opens its page.
    func onChevron(_ point: NSPoint) -> Bool {
        guard let chevron = heading.chevron else { return false }
        let frame = chevron.convert(chevron.bounds, to: self)
        return point.x <= frame.maxX + Metrics.gap
    }
}
