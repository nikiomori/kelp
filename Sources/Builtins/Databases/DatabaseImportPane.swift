import AppKit
import Core
import CoreDatabases
import DesignKit
import KelpKit

/// Import Connections, in Add Database's sheet. It lists one app's connections with a checkbox each; a connection
/// Kelp already has is unchecked and says so. Each also says why it's Production or what its SSH needs. Under the list,
/// the user picks whether to take the passwords too and whether this project's agents may use the connections now.
/// The password choice is worded for how the app keeps them (macOS asks for each, or Kelp reads the app's file). The
/// connections land in All my projects.
@MainActor
final class DatabaseImportPane: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private static let listHeight: CGFloat = 260   // the list of what to import
    /// Weak, because reading or importing can answer after the sheet has closed and gone.
    private weak var sheet: DatabaseSheet?
    private let app: AppModel, worktreeId: String
    private let source: ImportSource, file: String?
    private let table = NSTableView()
    private let passwords = NSButton(), useHere = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let go = NSButton()
    private let loading = LoadingView(rows: true)
    private let empty = EmptyStateView()
    private var rows: [ImportedDatabase] = []
    private var chosen = Set<String>()
    private(set) var view = NSView()

    init(sheet: DatabaseSheet, source: ImportSource, file: String?) {
        self.sheet = sheet
        app = sheet.app
        worktreeId = sheet.worktreeId
        self.source = source
        self.file = file
        super.init()
        build(in: sheet)
        Task { await load() }
    }

    private func build(in sheet: DatabaseSheet) {
        let title = NSTextField(labelWithString: String(localized: "Import from \(source.name)"))
        title.font = .ui(TextSize.body, weight: .semibold)
        let icon = NSImageView(image: DatabaseLook.appIcon(source.id))
        icon.widthAnchor.constraint(equalToConstant: Metrics.iconMenu + 4).isActive = true
        icon.heightAnchor.constraint(equalToConstant: Metrics.iconMenu + 4).isActive = true
        let heading = NSStackView(views: [icon, title])
        heading.spacing = Metrics.gapWide

        let column = NSTableColumn(identifier: .init("db"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = TextSize.of(Metrics.rowTwoLine)
        table.dataSource = self
        table.delegate = self
        table.style = .plain
        table.backgroundColor = .clear
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.heightAnchor.constraint(equalToConstant: Self.listHeight).isActive = true
        let list = NSView()   // the list, with its wait and its empty or error state over it
        list.pin(scroll)
        loading.place(in: list)
        empty.place(in: list)

        passwords.setButtonType(.switch)
        // macOS asks before each password is read from another app's keychain. So by default each password is read
        // when its database is first opened, not all at once now.
        passwords.state = source.passwords == "file" ? .on : .off
        passwords.isEnabled = source.passwords != "none"
        let project = app.projectName(app.worktree(worktreeId)?.repoId) ?? ""
        useHere.setButtonType(.switch)
        useHere.title = String(localized: "Let \(project)’s agents use them now (others read only)")
        useHere.state = .off
        status.font = .ui(TextSize.caption)
        status.textColor = .secondaryLabelColor

        let back = NSButton(title: String(localized: "Back"), target: self, action: #selector(backed))
        let buttons = sheet.buttons(back, go, target: self, action: #selector(imported))
        view = SheetForm.stack(
            [heading, list, passwords, useHere, status, buttons], wide: [list, status, buttons],
            width: DatabaseSheet.width)
        update()
    }

    private func load() async {
        empty.show(nil)
        loading.wait(String(localized: "Reading \(source.name)’s connections…"))
        let answer = await app.tryCall(
            DatabaseImportRead(worktreeId: worktreeId, source: source.id, file: file))
        await loading.settled()
        loading.show(nil)
        rows = answer.value ?? []
        chosen = Set(rows.filter { !$0.known }.map(\.id))
        if let error = answer.error {
            let again = ClosureButton(title: String(localized: "Try Again")) { [weak self] in
                Task { await self?.load() }
            }
            empty.showError(
                String(localized: "Couldn’t Read \(source.name)’s Connections"), text: error, buttons: [again])
        } else if rows.isEmpty {
            empty.show(
                String(localized: "No Connections Kelp Can Open"), symbol: DatabaseLook.symbol,
                text: String(localized: "Kelp opens Postgres, MySQL, SQLite and DuckDB."))
        }
        status.stringValue =
            rows.isEmpty
            ? ""
            : String(
                localized:
                    "They go to All My Databases, where you open them; agents see one once it’s used in a project.")
        table.reloadData()
        update()
    }

    private func update() {
        go.title = String(localized: "Import \(chosen.count)")
        go.isEnabled = !chosen.isEmpty
        passwords.title =
            switch source.passwords {
            case "keychain":
                String(
                    localized:
                        "Take all \(chosen.count) passwords now: macOS asks \(chosen.count) times. Else once each, when you open it"
                )
            case "file": String(localized: "Take the passwords: Kelp reads them from \(source.name)’s files")
            default: String(localized: "\(source.name) keeps no passwords Kelp can read: each is asked when first used")
            }
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    /// A list's row: the hover grey under the pointer, the selection on the same plate.
    func tableView(_ table: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { table.listRowView() }

    func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row], db = item.database
        let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
        check.tag = row
        check.state = chosen.contains(item.id) ? .on : .off
        check.setAccessibilityLabel(db.name)   // the checkbox has no title of its own: the name is beside it
        let name = NSTextField(labelWithString: db.name)
        name.font = .ui(TextSize.body)
        name.lineBreakMode = .byTruncatingTail
        let place = db.engine.isFile ? db.path ?? "" : "\(db.host ?? ""):\(db.port.map(String.init) ?? "")"
        let parts = [db.engine.displayName, place, db.group].compactMap { $0 }
        let detail = DatabaseSheet.small(
            item.known
                ? String(localized: "Kelp has it already")
                : (parts + [item.note].compactMap { $0 }).joined(separator: " · "))
        let words = NSStackView.column([name, detail], spacing: Metrics.lineGap)
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var views: [NSView] = [check, NSImageView(image: DatabaseLook.badge(db.engine, size: 16)), words, NSView()]
        if let chip = DatabaseLook.stageChip(db) { views.append(chip) }
        let line = NSStackView(views: views)
        line.spacing = Metrics.gapWide
        line.alignment = .centerY
        line.alphaValue = item.known ? 0.5 : 1
        line.toolTip = item.note
        return line
    }

    @objc private func toggled(_ sender: NSButton) {
        let id = rows[sender.tag].id
        if sender.state == .on { chosen.insert(id) } else { chosen.remove(id) }
        update()
    }

    // MARK: Buttons

    @objc private func imported() {
        go.isEnabled = false
        status.stringValue =
            passwords.state == .on && source.passwords == "keychain"
            ? String(localized: "macOS asks whether Kelp may read each password: type your Mac’s password, then Allow.")
            : String(localized: "Importing…")
        status.textColor = .secondaryLabelColor
        Task {
            let answer = await app.tryCall(
                DatabaseImport(
                    worktreeId: worktreeId, source: source.id, file: file,
                    ids: rows.map(\.id).filter(chosen.contains),
                    passwords: passwords.state == .on, useHere: useHere.state == .on))
            if let outcome = answer.value {
                done(outcome)
            } else {
                status.stringValue = answer.error ?? ""
                status.textColor = .textRed
                update()
            }
        }
    }

    /// Says in the sheet what came in: how many, which with passwords, which ask when opened, which couldn't come.
    private func done(_ outcome: ImportOutcome) {
        let title = NSTextField(
            labelWithString: String(localized: "Imported \(outcome.imported.count) into All My Databases"))
        title.font = .ui(TextSize.body, weight: .semibold)
        var lines: [String] = []
        if outcome.withPasswords > 0 {
            lines.append(String(localized: "\(outcome.withPasswords) with their passwords."))
        }
        if outcome.later > 0 {
            lines.append(
                String(
                    localized:
                        "\(outcome.later) read their password from \(source.name) when you first open them: macOS asks once each."
                ))
        }
        if outcome.denied {
            lines.append(
                String(localized: "You said Don’t Allow: the rest came without passwords, and ask when opened."))
        }
        let rest = outcome.imported.count - outcome.withPasswords - outcome.later
        if rest > 0, source.passwords == "none" {
            lines.append(String(localized: "\(rest) without passwords: Kelp asks for each when you open it."))
        }
        if useHere.state == .on {
            let project = app.projectName(app.worktree(worktreeId)?.repoId) ?? ""
            lines.append(String(localized: "\(project)’s agents can use them: read only where they’re Production."))
        } else {
            lines.append(
                String(localized: "Agents don’t see them until you choose Use in a project from a database’s menu."))
        }
        lines += outcome.skipped.map { String(localized: "Not imported: \($0)") }
        let text = NSTextField(wrappingLabelWithString: lines.joined(separator: "\n"))
        text.font = .ui(TextSize.row)
        text.textColor = .secondaryLabelColor
        let close = NSButton(title: String(localized: "Done"), target: self, action: #selector(finished))
        close.bezelStyle = .push
        close.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), close])
        let icon = NSImageView(image: .symbol("checkmark.circle.fill"))
        icon.symbolConfiguration = .chrome(Metrics.iconLarge)
        icon.contentTintColor = .secondaryLabelColor   // done, nothing waits: a filled grey check, no green
        let heading = NSStackView(views: [icon, title])
        heading.spacing = Metrics.gapWide
        let view = SheetForm.stack([heading, text, buttons], wide: [text, buttons], width: DatabaseSheet.width)
        sheet?.show(view, first: close)
    }

    @objc private func finished() { sheet?.end() }

    @objc private func backed() { sheet?.showStart() }
}
