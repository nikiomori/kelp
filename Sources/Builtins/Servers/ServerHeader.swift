import AppKit
import Core
import DesignKit
import KelpKit

/// The first row of a server's card, one line as tall as a project's row. It shows the machine, a word only when
/// something is wrong, and on the right CPU, memory and disk, each as a symbol and its percent (orange from 90), with
/// the rest in the tooltip. A click opens the server's tab. Under the pointer the icon turns into the chevron that
/// folds the server's projects away, as a project's icon does.
@MainActor
final class ServerHeader: NSTableCellView, SidebarRow {
    private static let plateSide: CGFloat = 20   // the plate behind the server's icon
    let host: String
    private weak var app: AppModel?
    /// The sidebar's side of the header: the fold, and the plate that the card's look puts under the icon.
    private let row: ServerRow
    private let title = NSTextField(labelWithString: "")
    private let word = NSTextField(labelWithString: "")
    /// The meters at the right, or why there are none.
    private let meters = NSStackView()
    private let note = NSTextField(labelWithString: "")
    private let cpu = Meter("cpu", String(localized: "CPU")), ram = Meter("memorychip", String(localized: "Memory"))
    private let disk = Meter("internaldrive", String(localized: "Disk"))
    private let glyph = NSImageView(image: .symbol("server.rack"))
    /// The striped plate under the icon, when that is all the card shows of being elsewhere (`ServerRow.plate`).
    private let plate = NSView()
    /// The same round button as a project's fold (`PointerButton.slot`).
    private lazy var fold = PointerButton.slot { [weak self] in self?.row.fold() }
    /// Whether the fold showed folded, so a change turns it as a project's does.
    private var shownFolded: Bool?

    init(host: String, app: AppModel, row: ServerRow) {
        self.host = host
        self.app = app
        self.row = row
        super.init(frame: .zero)
        glyph.symbolConfiguration = .chrome()
        glyph.contentTintColor = .secondaryLabelColor
        plate.wantsLayer = true
        plate.layer?.cornerRadius = Metrics.radiusSM
        plate.layer?.borderWidth = Metrics.hairline
        title.font = .ui(TextSize.body)   // regular, as every name in this column: semibold means news
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.init(2), for: .horizontal)
        word.font = .uiDigits(TextSize.caption)
        note.font = .ui(TextSize.caption)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.init(240), for: .horizontal)   // yields before the server's name
        meters.setViews([cpu, ram, disk, note], in: .leading)
        meters.spacing = Metrics.gap
        meters.detachesHiddenViews = true
        let slot = NSView()
        for view in [plate, glyph, fold] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(view)
            NSLayoutConstraint.activate([
                view.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                view.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
        }
        let row = NSStackView(views: [slot, title, word, meters])
        row.spacing = Metrics.gap
        row.detachesHiddenViews = true
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            slot.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            slot.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            plate.widthAnchor.constraint(equalToConstant: Self.plateSide),
            plate.heightAnchor.constraint(equalToConstant: Self.plateSide),
            fold.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            fold.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            // The same columns as a project's row (SidebarCell): the icon under the projects' icons, the name under
            // their names.
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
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

    override func setFrameSize(_ newSize: NSSize) {
        let old = frame.width
        super.setFrameSize(newSize)
        if newSize.width != old { fitMeters() }
    }
    /// All three meters stay while the server's name keeps its first few letters (`nameFloor`). Past that they step
    /// aside, the disk first, then memory, then the CPU; all are in the tooltip and on the server's tab.
    private func fitMeters() {
        let name = min(title.intrinsicContentSize.width, Self.nameFloor)
        let said = word.isHidden ? 0 : word.intrinsicContentSize.width + Metrics.gap
        var room = bounds.width - (2 + 16 + Metrics.gap + name + said + Metrics.gap) + meters.spacing
        for meter in [cpu, ram, disk] {
            let need = meter.fittingSize.width + meters.spacing, fits = meter.has && room >= need
            if fits { room -= need }
            meter.isHidden = !fits
        }
    }

    /// About seven letters, which is enough to tell servers apart.
    static let nameFloor: CGFloat = 52

    override func mouseEntered(with event: NSEvent) { showFold(true) }
    override func mouseExited(with event: NSEvent) { showFold(false) }
    private func showFold(_ on: Bool) {
        guard fold.isHidden == on else { return }
        fold.superview?.crossfade()   // the icon and the fold fade into each other, as on a project's row
        fold.isHidden = !on
        glyph.alphaValue = on ? 0 : 1
        plate.alphaValue = on ? 0 : 1
    }

    func update() {
        guard let app else { return }
        let stats = app.latest(HostEvent.self, host)?.stats
        title.stringValue = host
        let said = ServerActions.serverWord(app, host)
        let up = stats?.connected == true
        // When the server is off, the word goes to the right, where the meters would be.
        word.stringValue = up ? said?.text ?? "" : ""
        word.textColor = said?.color ?? .secondaryLabelColor
        word.isHidden = word.stringValue.isEmpty
        note.stringValue = stats == nil ? "" : up ? "" : said?.text ?? ""
        note.textColor = said?.color ?? .secondaryLabelColor
        note.isHidden = note.stringValue.isEmpty
        cpu.show(up ? stats?.cpu.map { Int($0.rounded()) } : nil)
        ram.show(up ? HostStats.percent(stats?.memory, stats?.memoryTotal) : nil)
        disk.show(up ? HostStats.percent(stats?.disk, stats?.diskTotal) : nil)
        fitMeters()
        let striped = row.plate()
        plate.isHidden = striped == nil
        if let striped {   // the appearance is current while the row updates
            plate.layer?.backgroundColor = striped.cgColor
            plate.layer?.borderColor = NSColor.separatorColor.cgColor
        }
        let folded = row.folded()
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

/// One meter on the header: a symbol and a percent without its sign (there's no room for three signs), orange from 90.
@MainActor
private final class Meter: NSStackView {
    private let value = NSTextField(labelWithString: "")
    init(_ symbol: String, _ name: String) {
        super.init(frame: .zero)
        let icon = NSImageView(image: .symbol(symbol, name, size: Metrics.iconTiny))
        icon.symbolConfiguration = .chrome(Metrics.iconTiny)
        icon.contentTintColor = .secondaryLabelColor
        value.font = .uiDigits(TextSize.caption)
        setViews([icon, value], in: .leading)
        spacing = Metrics.lineGap
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Whether the meter has a share to show. Whether it fits beside the name is for the header to say.
    private(set) var has = false
    func show(_ percent: Int?) {
        has = percent != nil
        guard let percent else { return }
        if let old = Int(value.stringValue), old != percent { value.roll(up: percent > old) }
        value.stringValue = "\(percent)"
        value.setAccessibilityLabel("\(percent)%")
        value.textColor = ServerReading.strained(Double(percent) / 100) ? .textOrange : .secondaryLabelColor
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
