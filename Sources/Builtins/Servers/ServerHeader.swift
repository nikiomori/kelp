import AppKit
import Core
import DesignKit
import KelpKit

/// A server's heading over its projects, one line as tall as a project's row, in the list's ink: the server's symbol
/// and name in grey, and a word only when something is wrong. Under the pointer its load comes after the name
/// (memory and disk, orange from 90), with the rest in the tooltip, and the icon turns into the chevron that folds the
/// server's projects away, as a project's icon does. A click opens the server's tab.
@MainActor
final class ServerHeader: NSTableCellView, SidebarRow {
    let host: String
    private weak var app: AppModel?
    /// The sidebar's side of the header: the fold and the list's ink.
    private let row: ServerRow
    let title = NSTextField(labelWithString: "")
    private let word = NSTextField(labelWithString: "")
    /// Memory and disk, shown under the pointer; when the server is off, why.
    let load = NSTextField(labelWithString: "")
    private let glyph = NSImageView(image: .symbol("server.rack"))
    /// The same round button as a project's fold (`PointerButton.slot`).
    private lazy var fold = PointerButton.slot { [weak self] in self?.row.fold() }
    /// Whether the fold showed folded, so a change turns it as a project's does.
    private var shownFolded: Bool?
    private(set) var hovering = false

    init(host: String, app: AppModel, row: ServerRow) {
        self.host = host
        self.app = app
        self.row = row
        super.init(frame: .zero)
        glyph.symbolConfiguration = .chrome()
        title.setContentHuggingPriority(.init(2), for: .horizontal)
        title.lineBreakMode = .byTruncatingTail
        load.lineBreakMode = .byClipping
        load.setContentCompressionResistancePriority(.init(240), for: .horizontal)   // yields before the server's name
        let slot = NSView()
        for view in [glyph, fold] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(view)
            NSLayoutConstraint.activate([
                view.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                view.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
        }
        let row = NSStackView(views: [slot, title, word, load])
        row.spacing = Metrics.gap
        row.detachesHiddenViews = true
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            slot.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            slot.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            fold.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            fold.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            // The same columns as a project's row (SidebarCell): the icon over the guide down to its projects.
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),   // the word and the load end on the edge
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        // The header follows every reading of its server; the sidebar's rows follow only what they show.
        track(owner: self, now: false) { [weak app, host] in
            app?.latest(HostEvent.self, host)
        } changed: { [weak self] _ in
            self?.update()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { showHover(true) }
    override func mouseExited(with event: NSEvent) { showHover(false) }
    func showHover(_ on: Bool) {
        guard hovering != on else { return }
        hovering = on
        fold.superview?.crossfade()   // the icon and the fold fade into each other, as on a project's row
        fold.isHidden = !on
        glyph.alphaValue = on ? 0 : 1
        update()
    }

    func update() {
        guard let app else { return }
        let (color, font) = row.ink()
        let stats = app.latest(HostEvent.self, host)?.stats
        title.stringValue = host
        title.font = font
        title.textColor = color.ink(.dim)
        glyph.contentTintColor = color.ink(.dim)
        let said = ServerActions.serverWord(app, host)
        let up = stats?.connected == true
        word.font = font
        word.stringValue = said?.text ?? ""
        // grey in the list's faint ink, a warning in its own colour
        word.textColor = said.map { $0.color == .secondaryLabelColor ? color.ink(.faint) : $0.color }
        load.attributedStringValue = Self.load(stats, font: font, color: color.ink(.faint))
        load.isHidden = !hovering || !up || load.stringValue.isEmpty
        word.isHidden = word.stringValue.isEmpty || !load.isHidden   // the load says it then, with the rest
        let folded = row.folded()
        fold.isHidden = !hovering
        fold.image = .symbol(
            folded ? "chevron.right" : "chevron.down",
            folded ? String(localized: "Expand") : String(localized: "Collapse"))
        fold.toolTip = fold.image?.accessibilityDescription
        if let was = shownFolded, was != folded, !fold.isHidden { fold.turn(from: folded ? -.pi / 2 : .pi / 2) }
        shownFolded = folded
        toolTip = Self.details(stats)
        setAccessibilityLabel(
            [String(localized: "Server \(host)"), said?.text, toolTip].compactMap { $0 }.joined(separator: ", "))
    }

    /// The load under the pointer: "mem 51%  disk 67%", a share orange from 90.
    static func load(_ stats: HostStats?, font: NSFont, color: NSColor) -> NSAttributedString {
        let parts = [
            HostStats.percent(stats?.memory, stats?.memoryTotal).map { (String(localized: "mem \($0)%"), $0) },
            HostStats.percent(stats?.disk, stats?.diskTotal).map { (String(localized: "disk \($0)%"), $0) }
        ].compactMap { $0 }
        let text = NSMutableAttributedString()
        for (index, (words, percent)) in parts.enumerated() {
            let strained = ServerReading.strained(Double(percent) / 100)
            text.append(
                NSAttributedString(
                    string: (index > 0 ? "  " : "") + words,
                    attributes: [.font: font, .foregroundColor: strained ? NSColor.textOrange : color]))
        }
        return text
    }

    /// The tooltip: everything read, a line each.
    static func details(_ stats: HostStats?) -> String? {
        guard let stats else { return nil }
        guard stats.connected else {
            return stats.error ?? String(localized: "Not connected. Click to open the server, which connects.")
        }
        func of(_ used: Int?, _ total: Int?) -> String? {
            guard let value = ServerReading.used(used, total), let percent = HostStats.percent(used, total) else {
                return nil
            }
            return "\(value) · \(percent)%"
        }
        let load = ServerReading.load(stats)
        return [
            serverLine(stats),
            stats.cpu.map {
                String(localized: "CPU \(Int($0.rounded()))%")
                    + (load.map { " · " + String(localized: "load \($0)") } ?? "")
            },
            of(stats.memory, stats.memoryTotal).map { String(localized: "Memory \($0)") },
            of(stats.swap, stats.swapTotal).map { String(localized: "Swap \($0)") },
            of(stats.disk, stats.diskTotal).map { String(localized: "Disk / \($0)") }
        ].compactMap { $0 }.joined(separator: "\n")
    }
}

/// The servers' headers in the sidebar: what they watch and their menus.
@MainActor
enum ServerHeaders {
    /// The hosts of the remote projects listed, watched for the mark on their icons (`WatchTopic.host`).
    private final class Watched { var hosts: Set<String> = [] }

    /// Watches each listed server while it's listed (every 10 s, never dialing).
    static func watchHosts(_ hosts: Set<String>, _ app: AppModel) {
        let watched = app.part { Watched() }
        for host in hosts.subtracting(watched.hosts) { app.watch(.host, host) }
        for host in watched.hosts.subtracting(hosts) { app.unwatch(.host, host) }
        watched.hosts = hosts
    }

    /// The header's menu; the sidebar adds how the card looks under it.
    static func serverMenu(_ menu: NSMenu, _ host: String, _ app: AppModel) {
        menu.add(String(localized: "Open Server")) { app.workbench.openServer(host) }
        menu.add(String(localized: "Open in Own Window")) { app.workbench.openInOwnWindow("host:" + host) }
        menu.addItem(.separator())
        menu.add(String(localized: "New Terminal on \(host)")) { ServerActions.runOnServer(app, host) }
        menu.add(String(localized: "Open htop")) { ServerActions.openHtop(app, host) }
        menu.addItem(.separator())
        menu.add(String(localized: "Add Project on \(host)…")) { app.workbench.addProject(onServer: host) }
        if app.latest(HostEvent.self, host)?.stats.connected == true {
            menu.add(String(localized: "Disconnect…")) { ServerActions.disconnectServer(app, host) }
        }
        menu.addItem(.separator())
        menu.add(String(localized: "Copy Host")) {
            copyText(host)
        }
        menu.addItem(.separator())
    }

    /// The menu items for a remote project: its server's tab, and htop on that server.
    static func serverItems(_ menu: NSMenu, _ host: String, _ app: AppModel) {
        menu.add(String(localized: "Open Server \(host)")) { app.workbench.openServer(host) }
        menu.add(String(localized: "Open htop on \(host)")) { ServerActions.openHtop(app, host) }
        menu.addItem(.separator())
    }
}
