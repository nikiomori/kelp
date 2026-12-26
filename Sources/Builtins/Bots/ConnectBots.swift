import AppKit
import Core
import DesignKit
import KelpKit

/// Helps the user find OpenBot's switch for each bot: a small window that stays over OpenBot, with the bots, the clicks
/// left for the one just opened, and what came of it, which Kelp sees by itself. Kelp doesn't turn the switch on: it
/// lets every program on this Mac in, so OpenBot leaves it to the user, and has no link to it. The app keeps one
/// (`app.part`).
@MainActor
final class ConnectBots: NSObject {
    /// Where a bot is on its way into Kelp. `silent`: its switch is on, and OpenBot runs but doesn't answer.
    enum Step { case open, waiting, connected, silent }

    private let app: AppModel
    private(set) var panel: FloatingPanel?
    private let ground = NSView()
    /// From `show` till it's closed. While it isn't, nothing is built.
    private var isUp = false
    /// In the order they were first shown in, so no row moves away from under the pointer.
    private var bots: [Bot] = []
    /// The bot whose chat was opened last, whose clicks are shown.
    private var opened: String?
    /// Since when OpenBot runs and doesn't answer, and how long it may take, as at its start.
    private var silentSince: Date?
    var patience: TimeInterval = 10
    private let later = Debounce()
    /// From Restart OpenBot till it had its time to start.
    private var restarting = false
    /// Whether OpenBot runs. A test says so itself.
    var isRunning: () -> Bool = { Bots.running != nil }

    init(app: AppModel) {
        self.app = app
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appQuit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        track(owner: self) { [app] in
            app.latest(BotsEvent.self)
        } changed: { [weak self] _ in
            self?.refresh()
        }
    }

    func show() {
        (bots, opened, silentSince) = ([], nil, nil)
        let panel = self.panel ?? make(), new = !isUp
        isUp = true
        refresh()
        if new, let screen = NSApp.mainWindow?.screen ?? NSScreen.main {
            // At the left: a bot's settings, with the switch, are at the right of OpenBot's window.
            let free = screen.visibleFrame, size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: free.minX + Metrics.sheetInset, y: free.midY - size.height / 2))
        }
        panel.floatIn()
        panel.orderFrontRegardless()
        panel.makeKey()
    }
    private func close() {
        isUp = false
        panel?.floatAway()
    }

    private func make() -> FloatingPanel {
        let panel = FloatingPanel(width: Metrics.bannerWidth, ground)
        panel.onEscape = { [weak self] in self?.close() }
        panel.setAccessibilityLabel(String(localized: "Connect your bots"))
        self.panel = panel
        return panel
    }

    func step(of bot: Bot) -> Step {
        guard let event = app.latest(BotsEvent.self), event.bots.contains(where: { $0.id == bot.id }) else {
            return bot.id == opened ? .waiting : .open
        }
        guard !event.open else { return .connected }
        if restarting { return .waiting }
        guard isRunning() else { return .connected }   // closed, the first message starts it
        return silentSince.map { Date().timeIntervalSince($0) >= patience } == true ? .silent : .waiting
    }

    private func refresh() {
        guard let panel, isUp, let event = app.latest(BotsEvent.self) else { return }
        let now = event.bots + (event.others ?? [])
        bots = bots.compactMap { old in now.first { $0.id == old.id } }
        bots += now.filter { bot in !bots.contains { $0.id == bot.id } }
        if event.open { restarting = false }
        if event.open || event.bots.isEmpty || restarting || !isRunning() {
            silentSince = nil
        } else if silentSince == nil {
            silentSince = Date()
            later.after(patience) { [weak self] in self?.refresh() }
        }
        if event.bots.contains(where: { $0.id == opened }), event.open { opened = nil }
        ground.subviews.forEach { $0.removeFromSuperview() }
        let waits = opened != nil && !event.bots.contains { $0.id == opened }
        ground.pin(content(connected: !event.bots.isEmpty, waits: waits))
        ground.layoutSubtreeIfNeeded()
        let size = NSSize(width: Metrics.bannerWidth, height: ground.fittingSize.height)
        // It grows down from where its title is, and up only where the screen ends.
        var frame = NSRect(origin: NSPoint(x: panel.frame.minX, y: panel.frame.maxY - size.height), size: size)
        if let free = panel.screen?.visibleFrame { frame.origin.y = max(frame.minY, free.minY + Metrics.gapWide) }
        panel.setFrame(frame, display: true)
    }
}

// What the window shows.
extension ConnectBots {
    private var width: CGFloat { Metrics.bannerWidth - 2 * Metrics.sheetInset }

    private func content(connected: Bool, waits: Bool) -> NSView {
        let title = NSTextField.label(
            String(localized: "Connect your bots"), font: .ui(TextSize.body, weight: .semibold))
        let list = NSStackView(views: bots.map(row))
        list.orientation = .vertical
        list.spacing = Metrics.gapWide
        var parts: [NSView] = [title, scroll(list)]
        if waits { parts.append(steps()) }
        parts.append(
            words(
                String(
                    localized: """
                        The switch lets any program on this Mac, your agents too, write to that bot and answer its \
                        questions.
                        """), color: .secondaryLabelColor, width: width))
        let done = TextButton(String(localized: "Done")) { [weak self] in self?.close() }
        let hide = TextButton(String(localized: "Hide")) { [weak self] in self?.hide() }
        let foot = NSStackView(views: [NSView()] + (connected ? [] : [hide]) + [done])
        foot.spacing = Metrics.gapWide
        parts.append(foot)
        let stack = NSStackView(views: parts)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.inset
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.sheetInset, left: Metrics.sheetInset, bottom: Metrics.sheetInset, right: Metrics.sheetInset)
        for part in parts { part.widthAnchor.constraint(equalToConstant: width).isActive = true }
        return stack
    }

    /// The bots, a few of them at a time.
    private func scroll(_ list: NSStackView) -> NSView {
        list.layoutSubtreeIfNeeded()
        let tall = list.fittingSize.height, most = 8 * (TextSize.of(Metrics.iconButton) + Metrics.gapWide)
        guard tall > most else { return list }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = list
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: most)
        ])
        return scroll
    }

    private func row(_ bot: Bot) -> NSView {
        let face = NSImageView()
        face.image = app.catalog.icon(bot.agent, size: Metrics.iconMenu)
        face.setContentHuggingPriority(.required, for: .horizontal)
        let step = step(of: bot), end = end(bot, step)
        let room = width - Metrics.iconMenu - 2 * Metrics.gapWide - end.fittingSize.width.rounded(.up)
        var names: [NSView] = [NSTextField.label(bot.name, font: .ui(TextSize.body, weight: .medium))]
        if step == .silent {
            let says = String(localized: "Switched on, but OpenBot doesn’t answer")
            names.append(words(says, size: TextSize.caption, color: .secondaryLabelColor, width: room))
        }
        let text = NSStackView(views: names)
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = Metrics.lineGap
        text.widthAnchor.constraint(equalToConstant: room).isActive = true
        let row = NSStackView(views: [face, text, end])
        row.spacing = Metrics.gapWide
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: TextSize.of(Metrics.iconButton)).isActive = true
        row.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row
    }
    private func end(_ bot: Bot, _ step: Step) -> NSView {
        func says(_ text: String) -> NSView {
            let label = NSTextField.label(text, font: .ui(TextSize.row), color: .secondaryLabelColor)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            return label
        }
        switch step {
        case .open:
            let button = TextButton(String(localized: "Open")) { [weak self] in self?.open(bot) }
            button.setAccessibilityLabel(String(localized: "Open \(bot.name) in OpenBot"))
            return button
        case .waiting: return says(String(localized: "Waiting…"))
        case .connected: return says("✓ " + String(localized: "Connected"))
        case .silent: return TextButton(String(localized: "Restart OpenBot")) { [weak self] in self?.restart() }
        }
    }

    private func steps() -> NSView {
        let lines = [
            String(localized: "Press **View agent settings** at the top of the bot’s chat"),
            String(localized: "Open **Permissions**"), String(localized: "Turn on **Local scripts**")
        ].enumerated().map { index, line in
            let number = NSTextField.label("\(index + 1).", font: .ui(TextSize.row), color: .secondaryLabelColor)
            let column = TextSize.of(Metrics.letterColumn)
            number.widthAnchor.constraint(equalToConstant: column).isActive = true
            let row = NSStackView(views: [number, words(line, width: width - 2 * Metrics.inset - column - Metrics.gap)])
            row.alignment = .firstBaseline
            row.spacing = Metrics.gap
            return row
        }
        let stack = FillStack(views: lines)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gapTight
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.inset)
        stack.fill = .fillRest
        stack.wantsLayer = true
        stack.layer?.cornerRadius = Metrics.radiusMD
        return stack
    }

    /// Words that go on under themselves, `**bold**` in them bold.
    private func words(
        _ text: String, size: CGFloat = TextSize.row, color: NSColor = .labelColor, width: CGFloat
    ) -> NSTextField {
        let shown = NSMutableAttributedString()
        for (index, part) in text.components(separatedBy: "**").enumerated() {
            shown.append(
                NSAttributedString(
                    string: part,
                    attributes: [
                        .font: NSFont.ui(size, weight: index % 2 == 1 ? .semibold : .regular),
                        .foregroundColor: color
                    ]))
        }
        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = shown
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width
        return label
    }
}

// What its buttons do.
extension ConnectBots {
    private func open(_ bot: Bot) {
        follow(bot)
        PreviewLinks.openInOpenBot(bot.id)
    }
    /// Shows the clicks left for `bot`, till it is in.
    func follow(_ bot: Bot) {
        opened = bot.id
        refresh()
    }

    private func hide() {
        close()
        app.settings.set(SettingKeys.botsInSidebar, false)
        Banner.show(String(localized: "Bots are hidden. Settings › Agents brings them back."))
    }

    /// Closes OpenBot as its own Quit does, and starts it again.
    private func restart() {
        Task {
            if app.latest(BotsEvent.self)?.busy == true {
                let alert = NSAlert(
                    question: String(localized: "Restart OpenBot while a bot is working?"),
                    detail: String(localized: "What the bot is doing now stops."),
                    action: String(localized: "Restart"))
                guard await runSheet(alert, on: panel) == .alertFirstButtonReturn else { return }
            }
            restarting = true
            refresh()
            guard let openBot = Bots.running else { return start() }
            openBot.terminate()   // it ends what its bots do first, and `appQuit` starts it again
            giveUp(after: 3 * patience)
        }
    }
    @objc private func appQuit(_ note: Notification) {
        let quit = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard quit?.bundleIdentifier == Bots.appId else { return }
        if restarting { start() } else { refresh() }
    }
    private func start() {
        Bots.launch()
        giveUp(after: patience)
    }
    private func giveUp(after wait: TimeInterval) {
        later.after(wait) { [weak self] in
            self?.restarting = false
            self?.refresh()
        }
    }
}
