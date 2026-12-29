import AppKit
import Core
import DesignKit
import KelpKit

/// The cells of a task's row in the table (`TaskTable`), one a column. The table gives a cell back for another row once
/// its own is out of sight or filled again, so each shows any task (`show`).
@MainActor
enum TaskTableCells {
    static func cell(_ column: TaskTable.Column, _ row: TaskRow, model: TasksModel, in table: NSTableView) -> NSView {
        let app = model.app
        func reused<Cell: NSView>(_ make: () -> Cell) -> Cell {
            let id = NSUserInterfaceItemIdentifier(column.rawValue)
            if let cell = table.makeView(withIdentifier: id, owner: nil) as? Cell { return cell }
            let cell = make()
            cell.identifier = id
            return cell
        }
        func grown() -> TaskPage? { row.grown(in: app.latest(TasksEvent.self, row.repo)?.pages ?? []) }
        switch column {
        case .name:
            let cell = reused(TaskNameCell.init)
            cell.show(app, row)
            return cell
        case .status:
            let status = row.status(inPR: model.inPR(row)), cell = reused(TaskFactCell.init)
            cell.label.stringValue = status.word
            cell.label.font = .ui(TextSize.caption)
            cell.label.textColor =
                status.needsYou ? .textOrange : status == .failed ? .textRed : .secondaryLabelColor
            return cell
        case .agent:
            let cell = reused(TaskAgentCell.init)
            cell.show(app, row)
            return cell
        case .files:
            let count = grown()?.files?.count ?? 0, cell = reused(TaskFactCell.init)
            cell.label.stringValue = count == 0 ? "" : count.formatted()
            cell.label.font = .uiDigits(TextSize.caption)
            return cell
        case .edited:
            let cell = reused(TaskEditedCell.init)
            cell.show(app, row, edited: row.edited(grown: grown()))
            return cell
        }
    }
}

extension NSView {
    /// Puts `view` in this cell of the table, centred on the row's height, in from the column's side.
    fileprivate func hold(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.gapWide),
            view.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            view.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
}

/// A word in its column.
@MainActor
private final class TaskFactCell: NSView {
    let label = NSTextField.label("", font: .ui(TextSize.caption), color: .secondaryLabelColor)
    init() {
        super.init(frame: .zero)
        hold(label)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

extension StatusMark {
    /// Shows `chat`'s mark, or none. A cell that stays in sight and takes another task has it at once (`fades` false):
    /// that task's mark doesn't fade in over the last one's.
    func show(_ chat: Session?, fades: Bool) {
        if !fades {   // the last task's goes first, hidden, as one in sight leaves a picture that fades
            (isHidden, status) = (true, nil)
            if let chat { follow(chat) }
        }
        status = chat?.status
        if let chat { follow(chat) }
        if !fades { layer?.removeAnimation(forKey: kCATransition) }
    }
}

/// The agent at work on the task and its chat's mark, nothing while none is.
@MainActor
private final class TaskAgentCell: NSView {
    private let face = NSImageView(), mark = StatusMark(.row), stack = NSStackView()
    /// The task it shows (`TaskRow.id`).
    private var id = ""

    init() {
        super.init(frame: .zero)
        stack.setViews([face, mark], in: .leading)
        stack.spacing = Metrics.gapTight
        hold(stack)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ app: AppModel, _ row: TaskRow) {
        let chats = (row.task.chats ?? []).compactMap(app.session)
        // The chat that matters most: one that asks, then fails, then works; the newest otherwise.
        let chat = chats.max { TaskWork.of([$0]) < TaskWork.of([$1]) } ?? chats.last
        stack.isHidden = chat == nil
        mark.show(chat, fades: id == row.id)
        id = row.id
        guard let chat else { return }
        face.image = app.catalog.icon(chat.agent, size: Metrics.iconSmall)
        stack.setAccessibilityLabel(app.catalog.name(chat.agent))
    }
}

/// The task's box and its words, on one line: the box is the person's (done, or given up with ⌥; a proposal's box
/// takes it), and closed words are grey, cancelled ones struck through.
@MainActor
final class TaskNameCell: NSView {
    private let box = NSButton.checkbox()
    private let name = NSTextField.label("", font: .ui(TextSize.row))
    private var onBox: () -> Void = {}

    init() {
        super.init(frame: .zero)
        box.target = self
        box.action = #selector(boxed)
        box.allowsMixedState = true
        name.cell?.wraps = false
        name.maximumNumberOfLines = 1
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let line = NSStackView(views: [box, name])
        line.spacing = Metrics.gap
        line.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.gap)
        pin(line)
        setAccessibilityElement(true)
        setAccessibilityRole(.row)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ app: AppModel, _ row: TaskRow) {
        let task = row.task
        onBox = {
            if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
                return TaskActions.set(app, row, .cancelled)
            }
            TaskActions.toggle(app, row)
        }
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
        name.attributedStringValue = NSAttributedString(string: task.title, attributes: attributes)
        setAccessibilityLabel(task.title)
    }

    @objc private func boxed() { onBox() }
}

/// When the task last changed, which gives way under the pointer to ▶ (do it with the last agent) and ⋯ (its menu),
/// as a row's actions do (`HoverActions`). ▶ shows only while no agent works on the task.
@MainActor
final class TaskEditedCell: NSView, Hoverable {
    private let time = NSTextField.label("", font: .uiDigits(TextSize.caption), color: .secondaryLabelColor)
    private let run = IconButton(.symbol("play.fill"), tip: "") {}
    private let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) {}
    private lazy var actions = HoverActions([run, more])

    init() {
        super.init(frame: .zero)
        actions.spacing = Metrics.iconGap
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

    func show(_ app: AppModel, _ row: TaskRow, edited: Double?) {
        setHover(false)   // it may have been under the pointer in the row it comes from
        time.stringValue = shortAgo(edited.map(Date.init(timeIntervalSince1970:)))
        time.font = .uiDigits(TextSize.caption)
        run.toolTip = String(localized: "Do with \(app.catalog.name(TaskActions.lastAgent(app)))")
        run.onClick = { TaskActions.run(app, row) }
        let idle = row.work == .none || row.work == .review
        run.isHidden = !(row.task.state == .open && row.task.proposed != true && idle)
        more.onClick = { [weak more] in
            let menu = NSMenu()
            TaskActions.fill(menu, app, row)
            more?.popUpMenuBelow(menu)
        }
    }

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
