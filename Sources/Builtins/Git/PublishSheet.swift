import AppKit
import Core
import DesignKit
import KelpKit

/// Publish to GitHub, for a repository with no remote yet. The sheet asks for the new repository's name (the project
/// folder's), its owner (the account gh is signed in to, or one of its organisations) and who can see it (private
/// unless asked), so Return publishes with nothing typed. gh then creates it, adds it as origin and pushes the branch.
/// When gh isn't installed or signed in, the sheet says so instead and runs the fix in a terminal tab.
/// Limit: a project on an SSH host isn't published: gh runs on this Mac, and the daemon refuses it with a banner.
@MainActor
final class PublishSheet: NSObject, NSTextFieldDelegate {
    private let app: AppModel, wid: String, branch: String
    let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: Metrics.sheetWidth, height: 10), styleMask: [.titled],
        backing: .buffered, defer: true)
    let name = NSTextField(), owner = NSPopUpButton(), taken = NSTextField(wrappingLabelWithString: "")
    let note = NSTextField(wrappingLabelWithString: ""), spinner = NSProgressIndicator.small()
    lazy var privately = radio(String(localized: "Private"))
    lazy var publicly = radio(String(localized: "Public"))
    private lazy var cancel = ClosureButton(title: String(localized: "Cancel")) { [weak self] in self?.close() }
    lazy var publish = ClosureButton(title: String(localized: "Publish")) { [weak self] in self?.primary() }
    /// What the default button does: publish, or run gh's fix.
    private var primary: () -> Void = {}
    private var form: NSGridView?
    private var published = false, closed = false

    /// Asks, then publishes. Returns true once the repository is on GitHub; false when the sheet was cancelled, or
    /// closed to set gh up first.
    static func run(_ app: AppModel, _ wid: String) async -> Bool {
        let owners = await app.tryCall(GitHubOwners(worktreeId: wid))
        let branch = await app.quiet(GitBranches(id: wid))?.current ?? "HEAD"
        let sheet = PublishSheet(app: app, wid: wid, branch: branch)
        if let error = owners.error {
            guard let fix = FixRecipes.fix(for: error)?.command, ["gh auth login", "brew install gh"].contains(fix)
            else {
                Banner.show(error, style: .error)
                return false
            }
            sheet.buildSetup(fix)
        } else {
            sheet.buildForm(owners.value ?? [])
        }
        _ = await runSheet(sheet.panel)
        return sheet.published
    }

    init(app: AppModel, wid: String, branch: String) {
        self.app = app
        self.wid = wid
        self.branch = branch
    }

    /// The project folder's name as GitHub would take it: what it can't hold becomes "-".
    static func repoName(_ folder: String) -> String {
        String(folder.map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) ? $0 : "-" })
    }

    // MARK: the form

    func buildForm(_ owners: [String]) {
        let title = NSTextField(labelWithString: String(localized: "Publish to GitHub"))
        title.font = .ui(TextSize.heading, weight: .semibold)
        let folder = app.repo(app.worktree(wid)?.repoId)?.path ?? app.worktree(wid)?.path ?? ""
        name.stringValue = Self.repoName((folder as NSString).lastPathComponent)
        name.delegate = self
        owner.addItems(withTitles: owners)
        if owners.count > 1 { owner.menu?.insertItem(.separator(), at: 1) }   // the account, then its organisations
        owner.target = self
        owner.action = #selector(changed)
        taken.font = .ui(TextSize.caption)
        taken.textColor = .textRed
        taken.isHidden = true
        privately.state = .on
        let seen = NSStackView(views: [
            choice(privately, String(localized: "You choose who can see it")),
            choice(publicly, String(localized: "Anyone on the internet can see it"))
        ])
        seen.orientation = .vertical
        seen.alignment = .leading
        seen.spacing = Metrics.gap
        note.font = .ui(TextSize.caption)
        note.textColor = .secondaryLabelColor
        spinner.isHidden = true
        let noting = NSStackView(views: [spinner, note])
        noting.spacing = Metrics.gapWide
        noting.alignment = .centerY
        let grid = SheetForm.grid([
            (String(localized: "Name"), name), ("", taken), (String(localized: "Owner"), owner),
            (String(localized: "Visibility"), seen), ("", noting)
        ])
        grid.row(at: 1).isHidden = true
        grid.row(at: 1).topPadding = -Metrics.gap   // the reason sits under its field
        form = grid
        primary = { [weak self] in self?.go() }
        changed()
        finish([title, grid], first: name)
    }

    /// A radio button and its line under its words.
    private func choice(_ button: NSButton, _ line: String) -> NSView {
        let words = NSTextField(labelWithString: line)
        words.font = .ui(TextSize.caption)
        words.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [button, words])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.lineGap
        // The line starts where the button's title does, past its circle.
        let indent = button.cell?.titleRect(forBounds: NSRect(origin: .zero, size: button.intrinsicContentSize)).minX
        stack.setCustomSpacing(Metrics.lineGap, after: button)
        words.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: indent ?? 0).isActive = true
        return stack
    }

    private func radio(_ title: String) -> NSButton {
        let button = NSButton(radioButtonWithTitle: title, target: self, action: #selector(picked(_:)))
        button.font = .ui(TextSize.body)
        return button
    }

    /// The two radios sit in their own stacks, so AppKit doesn't group them: the one picked turns the other off.
    @objc private func picked(_ button: NSButton) {
        privately.state = button === privately ? .on : .off
        publicly.state = button === publicly ? .on : .off
    }

    func controlTextDidChange(_: Notification) { changed() }

    /// The note follows the name and the owner, and a new name clears what was wrong with the last.
    @objc private func changed() {
        show(taken: nil)
        let full = "\(owner.titleOfSelectedItem ?? "")/\(name.stringValue)"
        say(String(localized: "Creates github.com/\(full), adds it as origin and pushes \(branch)."))
    }

    private func say(_ text: String, error: Bool = false) {
        note.stringValue = text
        note.textColor = error ? .textRed : .secondaryLabelColor
        SheetForm.fit(panel)
    }

    /// Shows why the name can't be had, under its field, with the field's edge in red; nil clears it.
    private func show(taken reason: String?) {
        taken.stringValue = reason ?? ""
        taken.isHidden = reason == nil
        form?.row(at: 1).isHidden = reason == nil
        name.wantsLayer = true
        name.layer?.cornerRadius = Metrics.radiusSM
        name.layer?.borderWidth = reason == nil ? 0 : 1
        name.layer?.borderColor = NSColor.systemRed.cgColor
        SheetForm.fit(panel)
    }

    func go() {
        let repo = name.stringValue.trimmingCharacters(in: .whitespaces), who = owner.titleOfSelectedItem ?? ""
        guard !repo.isEmpty, !who.isEmpty else { return NSSound.beep() }
        busy(true)
        say(String(localized: "Creating \(who)/\(repo) and pushing…"))
        let visibility: GitHubRepoCreate.Visibility = privately.state == .on ? .private : .public
        Task {
            let made = await app.tryCall(
                GitHubRepoCreate(worktreeId: wid, owner: who, name: repo, visibility: visibility))
            busy(false)
            guard let url = made.value else { return failed(made.error ?? "") }
            published = true
            app.watchAgain(.git, app.gitKey(wid))
            app.watchAgain(.ci, app.gitKey(wid))
            close()
            Banner.show(
                String(localized: "Published to \(who)/\(repo)"), style: .done,
                action: (String(localized: "Open on GitHub"), { Self.open(url) }))
        }
    }

    /// Says why it didn't publish: a name GitHub already has under its field, anything else in the note's place, and
    /// in a banner once the sheet was cancelled meanwhile.
    func failed(_ error: String) {
        guard !closed else { return Banner.show(error, style: .error) }
        if error.contains("already exists") { return show(taken: error) }
        say(error, error: true)
    }

    private func busy(_ on: Bool) {
        for control in [name, owner, privately, publicly, publish] as [NSControl] { control.isEnabled = !on }
        spinner.isHidden = !on
        if on { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private static func open(_ url: String) {
        guard let page = URL(string: url), page.scheme == "https" else { return }
        PreviewLinks.openOutside(page)
    }

    // MARK: gh not set up

    /// What stands in for the form while gh can't publish: why, the command that fixes it, and a button that runs it
    /// in a terminal tab.
    func buildSetup(_ fix: String) {
        let install = fix == "brew install gh"
        let icon = NSImageView(image: .symbol("person.badge.key"))
        icon.symbolConfiguration = .chrome(Metrics.iconEmpty)
        icon.contentTintColor = .tertiaryLabelColor
        let title = NSTextField(
            labelWithString: install
                ? String(localized: "Install the GitHub CLI first") : String(localized: "Sign in to GitHub first"))
        title.font = .ui(TextSize.heading, weight: .semibold)
        let text = NSTextField(
            wrappingLabelWithString: install
                ? String(localized: "Kelp publishes with the GitHub CLI, which isn’t installed on this Mac.")
                : String(localized: "Kelp publishes with the GitHub CLI, which isn’t signed in on this Mac."))
        text.font = .ui(TextSize.body)
        text.textColor = .secondaryLabelColor
        let command = NSTextField(labelWithString: fix)
        command.font = .uiMono(TextSize.caption)
        command.textColor = .secondaryLabelColor
        command.isSelectable = true
        for label in [title, text, command] { label.alignment = .center }
        let block = NSStackView(views: [icon, title, text, command])
        block.orientation = .vertical
        block.spacing = Metrics.gapWide
        block.setCustomSpacing(Metrics.gap, after: title)
        publish.title = install ? String(localized: "Install in Terminal") : String(localized: "Sign In in Terminal")
        primary = { [weak self] in
            self?.app.workbench.starter?.run(command: fix, title: String(localized: "GitHub CLI"))
            self?.close()
        }
        finish([block], first: nil)
    }

    // MARK: the sheet

    private func finish(_ parts: [NSView], first: NSView?) {
        publish.keyEquivalent = "\r"
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [NSView(), cancel, publish])
        buttons.spacing = Metrics.gapWide
        let wide = parts.filter { !($0 is NSGridView) } + [buttons]
        panel.contentView = SheetForm.stack(parts + [buttons], wide: wide, width: Metrics.sheetWidth)
        SheetForm.fit(panel)
        panel.initialFirstResponder = first
    }

    private func close() {
        closed = true
        panel.sheetParent?.endSheet(panel)
    }
}
