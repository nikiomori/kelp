// The inspector beside web pages. The user's pages stand under the panels' icons, by their sites' icons: the pinned
// ones and the few used last, one click away while another panel is open, or none. Only a column has the room for them.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit

/// The sites, with a line over them and New Tab at their end.
final class SiteColumn: NSStackView {
    let icons = CapsuleStack()
    let add = PanelIcon("plus", String(localized: "New Tab"))
    private(set) var sites: [PageSite] = []
    /// Whether it follows the browser's tabs already.
    var follows = false
    /// What a click on one does, with ⌥ or without, and a right-click.
    var onPick: (String, Bool) -> Void = { _, _ in }, items: (String) -> NSMenu? = { _ in nil }

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = Metrics.iconGap
        icons.orientation = .vertical
        icons.spacing = Metrics.iconGap
        let line = NSBox()
        line.boxType = .separator
        InspectorController.size(add)
        for part in [line, icons, add] as [NSView] { addArrangedSubview(part) }
        setCustomSpacing(Metrics.gapWide, after: line)
        line.widthAnchor.constraint(equalToConstant: Metrics.iconSlot).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// How many sites fit in `length`, with the line over them and New Tab under them.
    static func fits(in length: CGFloat) -> Int {
        let slot = Metrics.segment.height + Metrics.iconGap
        return max(Int((length - Metrics.gapWide - Metrics.hairline - slot) / slot), 0)
    }

    func show(_ next: [PageSite]) {
        icons.isHidden = next.isEmpty
        guard next != sites else { return }
        sites = next
        icons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let shown = next.map { site in
            let icon = PanelIcon(site.icon.resized(Metrics.iconSlot), site.name)
            icon.state = site.isOn ? .on : .off
            icon.target = self
            icon.action = #selector(pick(_:))
            icon.identifier = .init(site.id)
            icon.contextMenu = { [weak self] _ in self?.items(site.id) }
            InspectorController.size(icon)
            icons.addArrangedSubview(icon)
            return icon
        }
        icons.chosen = zip(next, shown).first { $0.0.isOn }?.1
    }
    @objc private func pick(_ icon: NSButton) {
        icon.identifier.map { onPick($0.rawValue, NSApp.currentEvent?.isClick(with: .option) == true) }
    }
}

/// How many sites there is room for now.
@MainActor @Observable
final class SiteRoom {
    var count = 0
}

extension InspectorController {
    /// How wide the column of the icons alone is.
    static var iconColumn: CGFloat { (Metrics.segment.width + columnEdge).rounded(.up) }

    /// The project the panel is about, while only a page is in sight and nothing else says it.
    var projectAbout: String? {
        guard app.workbench.sight == .web, shown?.role != .pages else { return nil }
        return app.projectName(app.worktree(app.workbench.mainWorkspaceId)?.repoId)
    }

    func addSites(to root: NSView) {
        let workbench = app.workbench
        sites.onPick = { workbench.place?.choose($0, beside: $1) }
        sites.items = { workbench.place?.menu(for: $0) }
        sites.add.target = self
        sites.add.action = #selector(newTab)
        sites.isHidden = true
        sites.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sites)
        sites.keepFromAgents()
        NSLayoutConstraint.activate([
            sites.topAnchor.constraint(equalTo: selector.bottomAnchor, constant: Metrics.gap),
            sites.centerXAnchor.constraint(equalTo: selector.centerXAnchor)
        ])
        track(owner: self) { [room, app] in
            room.count > 0 && app.uiState.loaded
                && (app.workbench.place != nil || app.uiState[StateKeys.browserSpaces] != nil)
        } changed: { [weak self] in
            if $0 { self?.followSites() }
        }
    }

    /// The browser is made with the first sites shown, and with it none of its pages. For who has no tabs yet it isn't
    /// made at all.
    private func followSites() {
        guard !sites.follows, let place = app.workbench.makePlace() else { return }
        sites.follows = true
        track(owner: self) { [room, weak place] in
            place?.sites(room.count) ?? []
        } changed: { [weak self] in
            self?.sites.show($0)
        }
    }

    /// Notes how many sites the icons leave room for. None show while the tabs' own list is open, nor with the icons in
    /// a row.
    func measureSites() {
        let column = selector.orientation == .vertical, listed = shown?.role == .pages && !isClosed
        let brings = app.extensions.all.place != nil
        let length = selector.frame.minY - Metrics.gap - Metrics.insetTrailing   // the inspector's view isn't flipped
        let count = column && !listed && brings ? SiteColumn.fits(in: length) : 0
        if room.count != count { room.count = count }
        if sites.isHidden != (count == 0) { sites.isHidden = count == 0 }
    }

    @objc private func newTab() { app.workbench.makePlace()?.newTab() }
}
