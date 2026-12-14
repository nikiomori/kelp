import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// The chosen commit under the Git page's table: its message and what to do with it on the left, its files with their
/// lines on the right. A click on a file opens what the commit did to it.
@MainActor
final class CommitDetailPane: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let view = NSView()
    /// What can be done to a commit, asked at the click.
    var actions: (() -> CommitActions?)?
    var project = ""

    private let app: AppModel
    private let message = NSStackView(), count = NSTextField(labelWithString: "")
    private let total = NSTextField(labelWithString: "")
    let files = KeyTable()
    private(set) var commit: GraphCommit?
    private(set) var changes: [FileChange] = []
    private var lines: [String: FileLines] = [:]
    private var folder: String?, reading: Task<Void, Never>?
    private let pause = Debounce()

    init(app: AppModel) {
        self.app = app
        super.init()
        let left = messagePane(), line = NSBox(), right = filesPane()
        line.boxType = .separator
        for part in [left, line, right] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            part.topAnchor.constraint(equalTo: view.topAnchor).isActive = true
            part.bottomAnchor.constraint(equalTo: view.bottomAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            line.leadingAnchor.constraint(equalTo: left.trailingAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            right.leadingAnchor.constraint(equalTo: line.trailingAnchor),
            right.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            right.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.4)
        ])
    }

    /// The message scrolls when it is longer than the pane.
    private func messagePane() -> NSView {
        let scroll = NSScrollView(), page = FlippedView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = page
        message.orientation = .vertical
        message.alignment = .leading
        message.spacing = Metrics.gapWide
        for part in [page, message] { part.translatesAutoresizingMaskIntoConstraints = false }
        page.addSubview(message)
        let room = Metrics.inset
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            page.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            message.topAnchor.constraint(equalTo: page.topAnchor, constant: room),
            message.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: room),
            message.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -room),
            message.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -room)
        ])
        return scroll
    }

    private func filesPane() -> NSView {
        count.font = .uiDigits(TextSize.caption)
        count.textColor = .secondaryLabelColor
        let head = NSStackView(views: [count, NSView(), total])
        head.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
        head.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.rowSection)).isActive = true
        let scroll = files.plainList("file")
        files.rowHeight = TextSize.of(Metrics.row)
        files.dataSource = self
        files.delegate = self
        files.target = self
        files.action = #selector(openFile)
        files.onReturn = { [weak self] in self?.openFile() }
        return stacked(head, scroll)
    }

    /// Shows the commit at once, as the history knows it, and its message and files when the daemon has read them.
    func show(_ commit: GraphCommit?, in folder: String?) {
        guard commit != self.commit || folder != self.folder else { return }
        let same = commit?.hash == self.commit?.hash && folder == self.folder
        self.commit = commit
        self.folder = folder
        guard !same else { return }
        reading?.cancel()
        fill(nil, [])
        pause.cancel()
        guard let commit, let folder else { return }
        // With an arrow key held, only the commit it stops at is read.
        pause.after(Motion.fast) { [weak self] in self?.read(commit, in: folder) }
    }

    private func read(_ commit: GraphCommit, in folder: String) {
        reading = Task { [weak self, app] in
            async let details = app.quiet(GitCommitDetails(id: folder, commit: commit.hash))
            async let files = app.quiet(GitCommitFiles(id: folder, commit: commit.hash))
            let read = await (details, files)
            guard !Task.isCancelled else { return }
            self?.fill(read.0, read.1 ?? [])
        }
    }

    func fill(_ details: CommitDetails?, _ files: [FileChange]) {
        changes = files
        lines = Dictionary((details?.lines ?? []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        count.stringValue = details == nil ? "" : String(localized: "\(files.count) files")
        total.attributedStringValue =
            details.map { GitFolders.changes(added: $0.added, removed: $0.removed) } ?? NSAttributedString()
        self.files.reloadData()
        message.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let commit else { return }
        var parts = [text(commit.title ?? commit.subject, .ui(TextSize.heading, weight: .semibold), .labelColor)]
        parts.append(byline(commit))
        let body = Self.body(of: commit, details?.body ?? "")
        if !body.isEmpty { parts.append(text(body, .ui(TextSize.row), .secondaryLabelColor)) }
        parts.append(buttons(commit))
        for part in parts { message.addArrangedSubview(part) }
        // The text wraps at the pane's width.
        for part in parts.dropLast() { part.widthAnchor.constraint(equalTo: message.widthAnchor).isActive = true }
    }

    /// The message under the heading. A merged pull request's heading is its title, the body's first line, so what
    /// goes under it is the merge's own subject and the rest.
    static func body(of commit: GraphCommit, _ body: String) -> String {
        guard let title = commit.title else { return CommitSubject.reflow(body) }
        let rest = body.hasPrefix(title) ? String(body.dropFirst(title.count)) : body
        return [commit.subject, CommitSubject.reflow(rest.trimmingCharacters(in: .whitespacesAndNewlines))]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The pull request a merge brought in, by the subject GitHub gives it.
    static func pullRequest(_ commit: GraphCommit) -> Int? {
        let start = "Merge pull request #"
        guard commit.subject.hasPrefix(start) else { return nil }
        return Int(commit.subject.dropFirst(start.count).prefix { $0.isNumber })
    }

    private func byline(_ commit: GraphCommit) -> NSView {
        let when = Date(timeIntervalSince1970: commit.date).formatted(date: .abbreviated, time: .shortened)
        let who = NSTextField.label(
            "\(commit.author) · \(when) ·", font: .ui(TextSize.caption), color: .secondaryLabelColor)
        let row = NSStackView(views: [who, CommitCardView.hashButton(commit.hash), NSView()])
        row.spacing = Metrics.gapTight
        return row
    }

    private func buttons(_ commit: GraphCommit) -> NSView {
        let open = TextButton(String(localized: "Open Changes")) { [weak self] in
            self?.actions?()?.act(.open, on: commit)
        }
        let more = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) {}
        more.onClick = { [weak self, weak more] in
            if let more { self?.actions?()?.card(commit, .menu(more)) }
        }
        var views: [NSView] = [open]
        if let number = Self.pullRequest(commit) {
            views.append(
                TextButton(String(localized: "Open Pull Request")) { [app, project] in
                    app.workbench.open(TabURI.pullRequest(repo: project, number: number))
                })
        }
        let row = NSStackView(views: views + [more])
        row.spacing = Metrics.gapWide
        return row
    }

    private func text(_ words: String, _ font: NSFont, _ color: NSColor) -> NSView {
        let field = NSTextField(wrappingLabelWithString: words)
        field.font = font
        field.textColor = color
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    // MARK: Files

    @objc private func openFile() {
        guard let commit, let folder, changes.indices.contains(files.actedRow) else { return }
        app.workbench.open(DiffTab.uri(folder, file: changes[files.actedRow].path, commit: commit.hash))
    }

    func numberOfRows(in tableView: NSTableView) -> Int { changes.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { tableView.listRowView() }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: FileCell.id, owner: nil) as? FileCell ?? FileCell()
        let change = changes[row], counted = lines[change.path]
        cell.show(
            change, icon: app.fileIcons.image((change.path as NSString).lastPathComponent),
            letter: SourceControlController.letter(change, .graph), indent: 0, actions: [],
            lines: counted.map { GitFolders.changes(added: $0.added, removed: $0.removed) })
        return cell
    }
}
