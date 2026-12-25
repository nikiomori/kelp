// The bar over the sidebar's list: All, each project's icon, ⋯N for those that don't fit, and +. A click on an icon
// narrows the list to that project; All lists every project again.
import AppKit
import Core
import DesignKit

/// The bar at the top of the list's card (`Bar.panel`). Its icons follow the list's order, a quiet project's grey at
/// half, as its row's is. What the list shows has a line under it, as the row you're on has (`SidebarCell`), and
/// while the list shows one project the other icons fade.
@MainActor
final class ProjectsBar: NSView {
    private weak var owner: SidebarController?
    private let app: AppModel
    private let bar = Bar.panel([])
    private let underline = CAShapeLayer()
    /// The items now, and what they were made from, so a refresh that changes nothing makes nothing.
    private var items: [(id: String, view: NSView)] = []
    private var made: [String] = []

    init(owner: SidebarController) {
        self.owner = owner
        app = owner.app
        super.init(frame: .zero)
        bar.stack.spacing = Metrics.gapTight
        bar.stack.edgeInsets.left = Metrics.gapWide
        pin(bar)
        wantsLayer = true
        layer?.addSublayer(underline)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The projects in the list's order, No Project left out: it isn't a project to pick.
    private var projects: [Repo] { app.arrangement.shownProjects.filter { !NoProject.holds($0) } }

    /// How many of `count` icons fit in `width` beside All, ⋯N and + (`words`: All's and ⋯N's widths), each item a
    /// gap from the next, inside the bar's sides. When all but one fit, the last takes ⋯N's place.
    static func fit(width: CGFloat, count: Int, words: (all: CGFloat, more: CGFloat)) -> Int {
        let pitch = Metrics.control + Metrics.gapTight
        let room =
            width - Metrics.gapWide - Metrics.insetTrailing - words.all - words.more - 2 * Metrics.gapTight - pitch
        let fit = max(Int(room / pitch), 0)
        return count > fit + 1 ? fit : count
    }

    override func layout() {
        super.layout()
        reload()
    }

    /// A right-click on the bar turns it off, where it's seen.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addToggle(SettingKeys.projectsBar, app, title: String(localized: "Projects Bar"))
        menu.addItem(.separator())
        menu.addSettingsLink(String(localized: "Sidebar Settings…"), section: "appearance", group: "Sidebar", app)
        return menu
    }

    /// Makes the items again when what they show changed: the projects, which are quiet, which one the list shows, how
    /// many fit, the ink.
    func reload() {
        guard let owner, !isHidden, bounds.width > 0 else { return }
        let all = projects, scope = owner.scope, ink = SidebarInk.of(app)
        let words = (
            word(String(localized: "All"), ink: ink, bold: true) { _ in }.fittingSize.width,
            word("⋯\(all.count)", ink: ink, bold: false) { _ in }.fittingSize.width
        )
        let shown = Self.fit(width: bounds.width, count: all.count, words: words)
        let quiet = all.map { owner.isQuietProject($0.id) }
        let key =
            all.map(\.id) + quiet.map(\.description) + ["\(shown)", scope ?? "", "\(ink.fg)", "\(ink.font)"]
            + all.map { app.arrangement.iconColor(folder: $0.path)?.rawValue ?? "" }
        if key != made {
            made = key
            make(all, shown: shown, quiet: quiet, ink: ink)
        }
        placeUnderline(ink)
    }

    private func make(_ all: [Repo], shown: Int, quiet: [Bool], ink: SidebarInk) {
        let scope = owner?.scope
        let allButton = word(String(localized: "All"), ink: ink, bold: true) { [weak self] _ in self?.owner?.scope = nil
        }
        allButton.contentTintColor = scope == nil ? ink(.full) : ink(.dim)
        allButton.toolTip = String(localized: "All Projects")
        allButton.setAccessibilityValue(scope == nil ? String(localized: "Selected") : nil)
        items = [("", allButton)]
        for (repo, grey) in zip(all.prefix(shown), quiet) { items.append((repo.id, icon(repo, grey: grey, ink: ink))) }
        if shown < all.count {
            let more = word("⋯\(all.count - shown)", ink: ink, bold: false) { [weak self] button in
                self?.showMore(Array(all.dropFirst(shown)), button)
            }
            more.contentTintColor = ink(.dim)
            more.toolTip = String(localized: "More Projects")
            items.append(("⋯", more))
        }
        let add = IconButton(
            .symbol("plus", String(localized: "Add Project")),
            tip: String(localized: "Add a project: a folder, a clone or one over SSH"), target: owner,
            action: #selector(SidebarController.addMenu(_:)))
        add.contentTintColor = ink(.dim)
        items.append(("+", add))
        bar.set(items.map(\.view))
    }

    /// "All" or "⋯N" in the list's own font.
    private func word(
        _ text: String, ink: SidebarInk, bold: Bool, press: @escaping @MainActor (NSView) -> Void
    ) -> IconButton {
        let button = IconButton(nil, tip: text) {}
        button.onClick = { [weak button] in if let button { press(button) } }
        button.title = text
        button.font = bold ? ink.news : ink.font
        return button
    }

    /// A project's icon. A click narrows the list to it.
    private func icon(_ repo: Repo, grey: Bool, ink: SidebarInk) -> IconButton {
        let image = ProjectIcon.image(for: repo.path, app: app)
        let sized = Self.small(grey ? ProjectIcon.greyed(image) : image)
        let name = app.projectName(repo.id) ?? repo.name
        let button = IconButton(sized, tip: name) { [weak self] in self?.owner?.scope = repo.id }
        let scope = owner?.scope
        button.alphaValue = (scope == nil || scope == repo.id ? 1 : Metrics.unavailable) * (grey ? 0.5 : 1)
        button.setAccessibilityValue(scope == repo.id ? String(localized: "Selected") : nil)
        return button
    }

    /// `image` in a row's icon square.
    private static func small(_ image: NSImage) -> NSImage {
        NSImage(size: NSSize(width: Metrics.iconSlot, height: Metrics.iconSlot), flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
    }

    /// The projects that didn't fit, as a menu. Picking one narrows the list to it.
    private func showMore(_ rest: [Repo], _ button: NSView) {
        let menu = NSMenu()
        for repo in rest {
            let item = menu.add(app.projectName(repo.id) ?? repo.name) { [weak self] in self?.owner?.scope = repo.id }
            item.image = Self.small(ProjectIcon.image(for: repo.path, app: app))
            item.state = owner?.scope == repo.id ? .on : .off
        }
        button.popUpMenuBelow(menu)
    }

    /// The line under what the list shows: All, or the icon of its one project. A project in the ⋯N menu marks ⋯N.
    private func placeUnderline(_ ink: SidebarInk) {
        let scope = owner?.scope ?? ""
        let view = items.first { $0.id == scope }?.view ?? items.first { $0.id == "⋯" && !scope.isEmpty }?.view
        layoutSubtreeIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let view else {
            underline.path = nil
            return
        }
        let frame = view.convert(view.bounds, to: self)
        let y = frame.minY - Metrics.lineGap
        let path = CGMutablePath()
        path.move(to: CGPoint(x: frame.minX + Metrics.gapTight, y: y))
        path.addLine(to: CGPoint(x: frame.maxX - Metrics.gapTight, y: y))
        underline.frame = bounds
        underline.path = path
        underline.strokeColor = ink(.full).cgColor
        underline.lineWidth = SidebarCell.underlineWidth
    }
}

extension SidebarController {
    /// Puts the bar at the top of the list's card while it's turned on (`SettingKeys.projectsBar`), level with the
    /// inspector's panel headers. Off, the card's first line is Add Project, above the projects it adds to,
    /// where people look for it: under the traffic lights, level with the tab strips and the inspector's panel icons.
    /// With nothing to count in that row, Add Project says its name from the row's start, where the counts begin, so
    /// the row isn't one button at the end of an empty band.
    func placeBar(_ bar: ProjectsBar, in root: NSView, card: NSView, content: NSView, scroll: NSView) {
        let add = NSButton.titlebar(
            "folder.badge.plus", String(localized: "Add Project"),
            tip: String(localized: "Add a project: a folder, a clone or one over SSH"))
        add.target = self
        add.action = #selector(addMenu(_:))
        add.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(add)
        addProject = add
        // Under the row, as over Chats: the list scrolls away under the line, not under the button.
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(line)
        let lineY = line.topAnchor.constraint(equalTo: content.topAnchor)
        NSLayoutConstraint.activate([
            lineY, line.heightAnchor.constraint(equalToConstant: Metrics.hairline),
            line.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        let addTrailing = add.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Metrics.gap)
        let addY = add.centerYAnchor.constraint(equalTo: root.topAnchor)
        addY.isActive = true
        track(owner: self) { [app] in
            TabStrip.height(app.settings)
        } changed: { band in
            addY.constant = WindowBar.height + band / 2
            lineY.constant = band
        }
        // The card starts level with the editor area's, its first line the bar or Add Project's row.
        card.topAnchor.constraint(equalTo: root.topAnchor, constant: WindowBar.height).isActive = true
        let on = [
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor)
        ]
        // The row stands on the rows' columns: its glyph over their icons, its words over their names.
        let column = SidebarOutline.lead + SidebarCell.lead
        let counts = column + (Metrics.iconSlot - Metrics.mark) / 2 - Metrics.inset   // their mark in the icons' slot
        // With the bar off, who needs you is in Add Project's row again, from the list's edge to the button.
        let off = [
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor),
            summary.centerYAnchor.constraint(equalTo: add.centerYAnchor),
            summary.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: counts)
        ]
        let counting = [
            addTrailing, summary.trailingAnchor.constraint(equalTo: add.leadingAnchor).withPriority(750),
            summary.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor)   // cut to the icons (`cut`)
        ]
        let named = [
            add.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: column),
            summary.trailingAnchor.constraint(equalTo: card.trailingAnchor)
        ]
        // The summary keeps this, so it holds the summary weakly: it goes with the sidebar, and stops placing views
        // that are no longer in one.
        let apply = { [app, weak summary] in
            guard let summary, add.superview != nil else { return }
            let shown = app.settings[SettingKeys.projectsBar], words = !shown && summary.isEmpty
            NSLayoutConstraint.deactivate(on + off + counting + named)
            // With the bar on, the counts ride in the title bar (`MainWindowController`) and the button is hidden.
            NSLayoutConstraint.activate(shown ? on + [counting[0]] : off + (words ? named : counting))
            bar.isHidden = !shown
            add.isHidden = shown
            line.isHidden = shown
            add.title = words ? String(localized: "Add Project") : ""
            add.font = .ui(TextSize.caption)   // the counts' words
            add.contentTintColor = words ? .secondaryLabelColor : nil
        }
        summary.emptied = { _ in apply() }
        track(owner: self) { [app] in
            Values(app.settings[SettingKeys.projectsBar], app.themes.chromeText)
        } changed: { _ in
            apply()
        }
    }

    /// The one project the list shows (the bar over it), or nil for all of them. It is kept across launches; one that
    /// is no longer listed (removed, or in another profile) reads as nil, and so does any while the bar is off.
    var scope: String? {
        get {
            guard app.settings[SettingKeys.projectsBar] else { return nil }
            return app.uiState["sidebar.scope"]?.string.flatMap { id in
                app.arrangement.shownProjects.contains { $0.id == id } ? id : nil
            }
        }
        set {
            guard newValue != scope else { return }
            app.uiState["sidebar.scope"] = newValue.map(JSONValue.string)
            refresh()
        }
    }

    /// Whether a project has nothing in it, as its row shows (`SidebarCell.isQuiet`): no screen with a row, no chat.
    /// The project on screen never is.
    func isQuietProject(_ id: String) -> Bool {
        let shown = app.workbench.workspaceId.flatMap { app.worktree($0)?.repoId }
        return !busyProjects.contains(id) && id != shown
    }
}
