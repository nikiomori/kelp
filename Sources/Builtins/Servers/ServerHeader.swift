import AppKit
import Core
import DesignKit
import KelpKit

/// A machine's heading over its projects, in the list's ink: this Mac's (`host` is "") or a server's symbol and name
/// in grey, and a word only when something is wrong. Its readings are on a second line under the name (CPU, memory
/// and disk, a reading orange from 90): a server's while it is connected, this Mac's read here every 10 s while the
/// heading shows. The rest is in the tooltip. Under the pointer the name comes up to full ink, the icon turns into the
/// chevron that folds the machine's projects away, as a project's icon does, and a "+" adds a project on it. Folded,
/// it shows the logos of the chats it holds that have something going on. A click opens the server's tab, or folds
/// this Mac's.
@MainActor
final class ServerHeader: NSTableCellView, SidebarRow {
    let host: String
    private weak var app: AppModel?
    /// The sidebar's side of the header: the fold and the list's ink.
    private let row: ServerRow
    let title = NSTextField(labelWithString: "")
    private let word = NSTextField(labelWithString: "")
    /// CPU, memory and disk, on the line under the name while the server is connected.
    let load = NSTextField(labelWithString: "")
    private let glyph: NSImageView
    /// Up to two logos of the chats a fold holds, and "+N" for the rest.
    let faces = NSStackView()
    private let more = NSTextField(labelWithString: "")
    lazy var add: IconButton = {
        let tip =
            host.isEmpty ? String(localized: "Add Project…") : String(localized: "Add Project on \(host)…")
        let button = IconButton(.symbol("plus"), tip: tip) { [weak self] in self?.addProject() }
        button.size = .row
        button.tints = (.tertiaryLabelColor, .secondaryLabelColor)
        button.isHidden = true
        return button
    }()
    /// This Mac's readings, read while the heading is in a window.
    private var here = ThisMacLoad()
    private var hereStats: HostStats?
    private var reading: Task<Void, any Error>?
    /// The same round button as a project's fold (`PointerButton.slot`).
    private lazy var fold = PointerButton.slot { [weak self] in self?.row.fold() }
    /// Whether the fold showed folded, so a change turns it as a project's does.
    private var shownFolded: Bool?
    private(set) var hovering = false
    /// The name's line: in the middle, or with the readings under it, hung from the top (the outline gives the row
    /// no room over the name then, `SidebarController.rest`).
    private var nameMiddle = NSLayoutConstraint(), nameTop = NSLayoutConstraint()

    init(host: String, app: AppModel, row: ServerRow) {
        self.host = host
        self.app = app
        self.row = row
        glyph = NSImageView(
            image: .symbol(host.isEmpty ? ThisMacLoad.isLaptop ? "laptopcomputer" : "desktopcomputer" : "server.rack"))
        super.init(frame: .zero)
        if host.isEmpty { hereStats = here.read() }
        glyph.symbolConfiguration = .chrome()
        faces.spacing = Metrics.gapTight
        faces.detachesHiddenViews = true
        title.setContentHuggingPriority(.init(2), for: .horizontal)
        title.lineBreakMode = .byTruncatingTail
        load.lineBreakMode = .byTruncatingTail
        let slot = NSView()
        for view in [glyph, fold] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(view)
            NSLayoutConstraint.activate([
                view.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                view.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
        }
        let row = NSStackView(views: [slot, title, word, faces, add])
        nameMiddle = row.centerYAnchor.constraint(equalTo: centerYAnchor)
        nameTop = row.centerYAnchor.constraint(equalTo: topAnchor)
        row.spacing = Metrics.gap
        row.detachesHiddenViews = true
        for view in [row, load] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            slot.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            slot.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            fold.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            fold.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            // The same columns as a project's row (SidebarCell): the icon over the guide down to its projects.
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),   // the word ends on the edge
            nameMiddle,
            load.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            load.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            load.topAnchor.constraint(equalTo: row.bottomAnchor, constant: Metrics.lineGap)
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

    /// This Mac's readings come every 10 s while the heading is in a window, the first CPU share a second in (it needs
    /// two reads).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reading?.cancel()
        reading = nil
        guard host.isEmpty, window != nil else { return }
        reading = Task { [weak self] in
            var wait = Duration.seconds(1)
            while true {
                try await Task.sleep(for: wait)   // throws once cancelled: the heading left the window
                guard let header = self else { return }
                header.hereStats = header.here.read()
                header.update()
                wait = .seconds(10)
            }
        }
    }

    private func addProject() {
        guard let app else { return }
        if host.isEmpty { app.extensions.run("workspace.addProject") } else { app.workbench.addProject(onServer: host) }
    }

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
        let stats = host.isEmpty ? hereStats : app.latest(HostEvent.self, host)?.stats
        title.stringValue = host.isEmpty ? String(localized: "This Mac") : host
        title.font = font
        title.textColor = color.ink(hovering ? .full : .dim)   // no fill marks the row under the pointer
        glyph.contentTintColor = color.ink(.dim)
        let said = host.isEmpty ? nil : ServerActions.serverWord(app, host)
        let up = stats?.connected == true
        word.font = font
        word.stringValue = said?.text ?? ""
        // grey in the list's faint ink, a warning in its own colour
        word.textColor = said.map { $0.color == .secondaryLabelColor ? color.ink(.faint) : $0.color }
        load.attributedStringValue = Self.load(stats, font: font, color: color.ink(.faint))
        load.isHidden = !up || load.stringValue.isEmpty
        word.isHidden = word.stringValue.isEmpty || !load.isHidden   // the readings say it then, with the rest
        nameTop.constant = TextSize.of(16) / 2
        nameMiddle.isActive = load.isHidden
        nameTop.isActive = !load.isHidden
        let folded = row.folded()
        showFaces(folded ? row.held() : [], app, color.ink(.dim), font)
        add.isHidden = !hovering
        fold.isHidden = !hovering
        fold.image = .symbol(
            folded ? "chevron.right" : "chevron.down",
            folded ? String(localized: "Expand") : String(localized: "Collapse"))
        fold.toolTip = fold.image?.accessibilityDescription
        if let was = shownFolded, was != folded, !fold.isHidden { fold.turn(from: folded ? -.pi / 2 : .pi / 2) }
        shownFolded = folded
        toolTip = Self.details(stats)
        setAccessibilityLabel(
            [host.isEmpty ? title.stringValue : String(localized: "Server \(host)"), said?.text, toolTip]
                .compactMap { $0 }.joined(separator: ", "))
    }

    /// The logos of the chats a fold holds, the two most pressing with their state in a corner, then "+N".
    private func showFaces(_ chats: [Session], _ app: AppModel, _ dim: NSColor, _ font: NSFont) {
        let shown = chats.prefix(2)
        if faces.arrangedSubviews.count != shown.count + 1 {
            faces.setViews(shown.map { _ in AgentFace(side: AgentFace.side) } + [more], in: .leading)
        }
        for (face, session) in zip(faces.arrangedSubviews.compactMap { $0 as? AgentFace }, shown) {
            face.image = session.agent.flatMap { app.catalog.icon($0, size: AgentFace.side) }
            face.mark.status = session.shownStatus
            face.mark.follow(session)
            face.cut()
            face.toolTip = app.catalog.displayName(session)
        }
        more.stringValue = chats.count > 2 ? "+\(chats.count - 2)" : ""
        more.font = font
        more.textColor = dim
        more.isHidden = more.stringValue.isEmpty
        faces.isHidden = chats.isEmpty
    }

    /// The readings under the name: a chip, a memory stick and a drive, each with its share ("12%"), a share and its
    /// icon orange from 90. The tooltip and the row's label name them in words.
    static func load(_ stats: HostStats?, font: NSFont, color: NSColor) -> NSAttributedString {
        let parts = [
            stats?.cpu.map { ("cpu", String(localized: "CPU"), Int($0.rounded())) },
            HostStats.percent(stats?.memory, stats?.memoryTotal).map {
                ("memorychip", String(localized: "Memory"), $0)
            },
            HostStats.percent(stats?.disk, stats?.diskTotal).map { ("internaldrive", String(localized: "Disk"), $0) }
        ].compactMap { $0 }
        let text = NSMutableAttributedString()
        for (index, (symbol, name, percent)) in parts.enumerated() {
            let ink = ServerReading.strained(Double(percent) / 100) ? NSColor.textOrange : color
            let part = NSMutableAttributedString(string: index > 0 ? "  " : "")
            if let image = NSImage.symbol(symbol, name).withSymbolConfiguration(.chrome(font.pointSize)) {
                let icon = NSTextAttachment()
                icon.image = image
                // On the digits' middle, as `NSAttributedString.signed` sets its arrow.
                icon.bounds = NSRect(
                    origin: NSPoint(x: 0, y: (font.capHeight - image.size.height) / 2), size: image.size)
                part.append(NSAttributedString(attachment: icon))
            }
            part.append(NSAttributedString(string: "\u{2009}\(percent)%"))   // a thin space after the icon
            // One line, cut with an ellipsis: without a style of its own, the label wraps the string at a word.
            part.addAttributes(
                [.font: font, .foregroundColor: ink, .paragraphStyle: NSParagraphStyle.truncatingTail],
                range: NSRange(location: 0, length: part.length))
            text.append(part)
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
    /// The hosts of the remote projects listed, watched for the mark on their icons (`WatchTopic.host`). A type of its
    /// own, because the app keeps one part of each type.
    @MainActor private final class Hosts {
        let watched: WatchedSet
        init(_ app: AppModel) { watched = WatchedSet(.host, in: app) }
    }

    /// Watches each listed server while it's listed (every 10 s, never dialing).
    static func watchHosts(_ hosts: Set<String>, _ app: AppModel) { app.part { Hosts(app) }.watched.keys = hosts }

    /// The header's menu; the sidebar adds how the card looks under it. This Mac's adds a project.
    static func serverMenu(_ menu: NSMenu, _ host: String, _ app: AppModel) {
        guard !host.isEmpty else {
            menu.add(String(localized: "Add Project…")) { app.extensions.run("workspace.addProject") }
            return
        }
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
