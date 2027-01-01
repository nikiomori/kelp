import AppKit
import Core
import CoreDatabases
import DesignKit
import EditorKit

/// The question an agent asks before it changes a database (`kelp db query`), as a card over the bottom of the agent's
/// terminal and over the rows of the database's tab: one look in both places. Its title asks ("Allow Claude Code to
/// change 43 rows of orders?"), a grey line says the change was tried and rolled back so nothing has changed yet, then
/// come the whole statement in the editor's SQL colours and the first rows of the change as plain text, each value as
/// it was and as it becomes (`ChangePreview`). Show All 43 Rows is a link (`onShow`: the chat's opens the database's
/// tab, the tab's shows the run); Deny, Allow All in This Chat and Allow answer as an answer to a permission prompt is
/// sent, and Allow is the accent. `show` reads the change's rows from `db.result`.
@MainActor
package final class DatabaseAskCard: NSView {
    private let app: AppModel, worktree: String
    let title = NSTextField(wrappingLabelWithString: "")
    /// "shop · tried first and rolled back: nothing has changed yet", in grey under the title.
    let place = NSTextField(wrappingLabelWithString: "")
    let sql = NSTextField(wrappingLabelWithString: "")
    /// Only for several statements asked for as one: they apply together or not at all.
    private let detail = NSTextField(wrappingLabelWithString: "")
    /// What makes the change worth a second look (`ChangeRisk`), on an orange line under the title. Hidden for a plain
    /// change.
    let risk = NSTextField(wrappingLabelWithString: "")
    lazy var riskLine = FillStack(views: [risk])
    private let preview = ChangePreview()
    lazy var showButton = PointerButton.link("", font: .ui(TextSize.row)) { [weak self] in self?.showRows() }
    /// Hidden for a change that always asks (`DatabaseRun.alwaysAsks`); in a narrow place it gives way to Allow.
    lazy var allowAll = NSButton(title: Notifications.allowAll, target: self, action: #selector(allowedAll))
    let buttons = NSStackView()
    /// Show All Rows: opens the database's tab on the run, beside the chat, unless set otherwise.
    package lazy var onShow: (DatabaseRun) -> Void = { [app, worktree] run in
        app.workbench.open(DatabaseTabURI.uri(worktree: worktree, name: run.database, run: run.id), split: .right)
    }
    private var asking: DatabaseRun?

    package init(app: AppModel, worktree: String) {
        self.app = app
        self.worktree = worktree
        super.init(frame: .zero)
        let mark = NSImageView(image: .symbol("cylinder.split.1x2", String(localized: "Database")))
        mark.symbolConfiguration = .chrome(Metrics.segmentPoint)   // as the limit strip's, beside the same title
        mark.contentTintColor = .textOrange
        title.font = .ui(TextSize.body, weight: .semibold)
        place.font = .ui(TextSize.caption)
        place.textColor = .secondaryLabelColor
        sql.font = .uiMono(TextSize.caption)
        // The whole statement, so what runs can be read before Allow. Limit: one past 12 lines is cut, whole in the
        // tooltip and on Show All Rows.
        sql.maximumNumberOfLines = 12
        sql.lineBreakMode = .byTruncatingTail
        detail.font = .ui(TextSize.row)
        risk.font = .ui(TextSize.row, weight: .medium)
        risk.textColor = .textOrange
        risk.maximumNumberOfLines = 3
        riskLine.fill = .fillTint(.needsYou)
        riskLine.layer?.cornerRadius = Metrics.radiusSM
        riskLine.edgeInsets = NSEdgeInsets(
            top: Metrics.lineGap, left: Metrics.gap, bottom: Metrics.lineGap, right: Metrics.gap)
        riskLine.isHidden = true
        // They are sentences: they aren't cut in the middle, they take another line.
        title.maximumNumberOfLines = 2
        place.maximumNumberOfLines = 2
        detail.maximumNumberOfLines = 3
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let deny = NSButton(title: String(localized: "Deny"), target: self, action: #selector(denied))
        let allow = NSButton(title: String(localized: "Allow"), target: self, action: #selector(allowed))
        // None takes Return, the terminal does.
        for button in [deny, allowAll] { button.bezelStyle = .push }
        NSButton.primary(allow)
        let head = NSStackView(views: [mark, title])
        head.spacing = Metrics.gap
        head.alignment = .firstBaseline
        buttons.setViews([showButton, NSView(), deny, allowAll, allow], in: .leading)
        buttons.spacing = Metrics.gapWide
        // In a narrow place Allow All goes before the card widens its pane, so Allow stays inside it.
        buttons.setVisibilityPriority(.detachOnlyIfNecessary, for: allowAll)
        buttons.setClippingResistancePriority(.init(2), for: .horizontal)
        let stack = NSStackView.column([head, place, riskLine, sql, preview, detail, buttons], spacing: Metrics.gap)
        stack.setCustomSpacing(Metrics.lineGap, after: head)
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.inset)
        for view in [head, place, riskLine, sql, detail, buttons] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Metrics.inset).isActive = true
        }
        pin(FloatingCard(stack))
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Where even without Allow All the line is too short for the link and the buttons, the link stands over them.
    override package func layout() {
        super.layout()
        guard let stack = buttons.superview as? NSStackView else { return }
        let line = buttons.views.filter { ![showButton, allowAll].contains($0) } + [showButton]
        let asked = line.reduce(-buttons.spacing) { $0 + $1.fittingSize.width + buttons.spacing }
        let fits = asked <= bounds.width - 2 * Metrics.inset   // the stack inside gets its width later
        guard fits != (showButton.superview === buttons) else { return }
        if fits {
            buttons.insertView(showButton, at: 0, in: .leading)
        } else {
            stack.insertArrangedSubview(showButton, at: stack.arrangedSubviews.firstIndex(of: buttons) ?? 0)
        }
    }

    /// Shows the question `run` asks, or goes when it is nil. It is filled in before it comes in, so it doesn't grow
    /// when the rows arrive, and goes the way a row does.
    package func show(_ run: DatabaseRun?) {
        asking = run
        guard let run else {
            if !isHidden, let superview { leaveGhost(in: superview) }
            isHidden = true
            return
        }
        Task { [weak self, app, worktree] in
            let rows = await app.quiet(DatabaseResultRead(worktreeId: worktree, id: run.id)) ?? nil
            guard let self, self.asking?.id == run.id else { return }
            self.say(run, rows)
            guard self.isHidden else { return }
            self.isHidden = false
            self.comeIn()
        }
    }

    /// Fills in the words and the rows. When the change's rows are known, the title asks about that many rows of that
    /// table, and Show All says how many there are.
    func say(_ run: DatabaseRun, _ rows: QueryResult?) {
        let who =
            run.session.flatMap(app.session).map { app.catalog.name($0.agent) } ?? String(localized: "the agent")
        allowAll.isHidden = run.alwaysAsks == true || run.session == nil
        needsLayout = true   // the link's other words can need another place, though the card stays as tall
        sql.attributedStringValue =
            CodeGrammar(fileName: "statement.sql")?.colored(run.sql, font: .uiMono(TextSize.caption))
            ?? NSAttributedString(string: run.sql, attributes: [.font: NSFont.uiMono(TextSize.caption)])
        sql.toolTip = run.sql
        sql.isHidden = rows?.statements != nil   // with several statements, each has its own line
        place.stringValue =
            rows == nil
            ? String(localized: "\(run.database) · it couldn’t be tried first: nothing has changed yet")
            : String(localized: "\(run.database) · tried first and rolled back: nothing has changed yet")
        let said = rows?.risk.map(Self.sentence)
        risk.stringValue = said ?? ""
        riskLine.isHidden = said == nil
        detail.isHidden = true
        if let parts = rows?.statements { return say(run, parts, who) }
        let shown = rows.map(preview.show) ?? 0
        preview.isHidden = shown == 0
        showButton.title = String(localized: "Show Rows")
        guard shown > 0, let rows, let table = rows.change?.tableName else {
            title.stringValue =
                run.changed.map {
                    $0 == 1
                        ? String(localized: "Allow \(who) to change 1 row in \(run.database)?")
                        : String(localized: "Allow \(who) to change \($0) rows in \(run.database)?")
                } ?? String(localized: "Allow \(who) to change \(run.database)?")
            return
        }
        title.stringValue =
            rows.total == 1
            ? String(localized: "Allow \(who) to change 1 row of \(table)?")
            : String(localized: "Allow \(who) to change \(rows.total) rows of \(table)?")
        if rows.total > shown { showButton.title = String(localized: "Show All \(rows.total) Rows") }
    }

    /// Fills in the card for several statements asked for as one. Each gets a line, and a note says that they all
    /// apply or none do.
    private func say(_ run: DatabaseRun, _ parts: [StatementResult], _ who: String) {
        let shown = preview.show(statements: parts)
        preview.isHidden = false
        title.stringValue = String(localized: "Allow \(who) to change \(run.database)?")
        detail.stringValue = String(localized: "\(parts.count) statements in one transaction: all of them or none.")
        detail.isHidden = false
        showButton.title =
            parts.count > shown
            ? String(localized: "Show All \(parts.count) Statements") : String(localized: "Show Statements")
    }

    /// The line for what makes a change worth a second look: only these kinds have one.
    static func sentence(_ risk: ChangeRisk) -> String {
        let table = risk.tableName, column = risk.columnName ?? ""
        switch risk.kind {
        case .noWhere: return String(localized: "No WHERE: every row of \(table) changes.")
        case .noUndo: return String(localized: "Undo This Change can’t put these rows back.")
        case .dropColumn:
            guard let n = risk.values else {
                return String(
                    localized:
                        "Drops a column: the values of \(column) go with it. Undo This Change can’t bring them back.")
            }
            return n == 1
                ? String(
                    localized:
                        "Drops a column: 1 value of \(column) goes with it. Undo This Change can’t bring it back.")
                : String(
                    localized:
                        "Drops a column: \(n) values of \(column) go with it. Undo This Change can’t bring them back.")
        case .drop:
            guard let n = risk.values else {
                return String(localized: "Drops \(table). Undo This Change can’t bring it back.")
            }
            return n == 1
                ? String(
                    localized: "Drops a table: 1 row of \(table) goes with it. Undo This Change can’t bring it back.")
                : String(
                    localized:
                        "Drops a table: \(n) rows of \(table) go with it. Undo This Change can’t bring them back.")
        case .truncate:
            guard let values = risk.values else {
                return String(localized: "Empties \(table). Undo This Change can’t bring its rows back.")
            }
            return values == 1
                ? String(localized: "Empties a table: 1 row of \(table) goes. Undo This Change can’t bring it back.")
                : String(
                    localized: "Empties a table: \(values) rows of \(table) go. Undo This Change can’t bring them back."
                )
        }
    }

    private func showRows() {
        if let asking { onShow(asking) }
    }
    @objc private func allowed() { answer("allow") }
    @objc private func allowedAll() {
        if let run = asking, let session = run.session { Notifications.allowAll(app, session, run: run.id) }
    }
    @objc private func denied() { answer("deny") }
    private func answer(_ action: String) {
        guard let run = asking, let session = run.session else { return }
        Notifications.answer(app, session, action, question: app.session(session)?.summary, run: run.id)
    }
}
