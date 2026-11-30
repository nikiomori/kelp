import AppKit
import Core
import DesignKit
import WorkbenchKit

/// The ⌘P palette, which lists files, worktrees, agents, tabs and commands in one fuzzy list. "#123" finds a pull
/// request, ":120" a line, "@" a symbol, and "/" only files. ⇧⌘P lists commands only.
/// With the field empty, it lists the agents to get back to (those that need you first) on ⌘1–⌘6, in an order that
/// holds still while it's open. ⇧↩ opens the choice in a split. A setting with choices (Color Theme, File Icon Theme,
/// on/off…) lists them right here, with the one in effect ticked. For looks, moving through them tries each one on,
/// ↩ keeps it, and esc goes back.
@MainActor
final class QuickOpen: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let app: AppModel
    init(app: AppModel) {
        self.app = app
        super.init()
    }

    var choosing: Choosing?
    var rows: [Row] = [] {
        didSet {
            var count = 0
            itemIndex = rows.map { row in
                defer { if row.isItem { count += 1 } }
                return count
            }
        }
    }
    /// The position of each row among the items, not counting headings. ⌘1–⌘6 go by it.
    private(set) var itemIndex: [Int] = []
    /// The file's symbols while ⌘P is open (`QuickOpenPrefixes`).
    var symbols: (path: String, items: [Item])?
    var symbolLoad: Task<Void, Never>?

    var panel: QuickPanel!
    /// The items the empty field shows, made once per opening so rows don't move under the pointer.
    var recents: [Item] = []
    var showingRecents = false
    /// The task making a built-in's list for what's typed after its character (such as "#" for pull requests).
    var prefixedLoad: Task<Void, Never>?
    var filesLoad: Task<Void, Never>?
    /// The typed query's matches being scored; the next keystroke cancels it.
    var scoring: Task<Void, Never>?
    let field = PaletteField()
    let table = PaletteTable()
    let keys = Keycaps()
    var all: [Item] = [] {
        didSet { allKeys = all.map(Self.key) }
    }
    /// The keys `all` is scored by, made along with `all` rather than on every key.
    private(set) var allKeys: [Match] = []
    /// The workspace's files, with their paths and fuzzy-match keys, made once per listing. A file's item is made only
    /// once its row is shown.
    var files = Files()
    struct Files {
        var root = "", paths: [String] = [], fuzzy: [ProjectFiles.FuzzyPath] = []
    }
    var commandsOnly = false
    /// The title bar's Search pill, which the palettes grow out of.
    weak var anchor: NSView?
    /// A list that replaces the palette's own, such as tmux sessions (`showTmux`) or a built-in's list (`showList`). It
    /// gives the rows for what is typed, and is nil while the palette shows its own list.
    var own: (@MainActor (String) async -> [Item])?
    var tmuxLoad: Task<[Tmux.Session], Never>?

    /// Shows the palette. `text` is what the field starts with (":" for Go to Line).
    func show(commandsOnly: Bool, text: String = "") {
        if panel == nil { build() }
        self.commandsOnly = commandsOnly
        symbols = nil
        list(query: "")
        if !text.isEmpty {
            field.stringValue = text
            filter()
        }
        present()
    }

    /// Shows the panel under the title bar's Search pill (`anchor`), or under the top of the window without the pill
    /// on screen, and lets it come in (`floatIn`; already up, after ⌘P again or ⇧⌘P, it stays as it is). It takes the
    /// keys at once, so typing never waits for the motion.
    func present() {
        if let window = anchor?.window ?? NSApp.mainWindow {
            let size = panel.frame.size, windowFrame = window.frame
            if let pill = anchor, pill.window === window, !pill.isHiddenOrHasHiddenAncestor {
                let pillFrame = window.convertToScreen(pill.convert(pill.bounds, to: nil))
                let left = min(
                    max(pillFrame.midX - size.width / 2, windowFrame.minX + 8), windowFrame.maxX - size.width - 8)
                panel.setFrameOrigin(NSPoint(x: left, y: pillFrame.maxY + Metrics.gap - size.height))
            } else {
                panel.setFrameOrigin(
                    NSPoint(x: windowFrame.midX - size.width / 2, y: windowFrame.maxY - size.height - 120))
            }
        }
        panel.floatIn()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    /// Shows the palette's own list (not a setting's choices), with `query` typed.
    func list(query: String) {
        stopChoosing()
        tmuxLoad?.cancel()
        own = nil
        // The palette is worded as the title bar's Search pill is.
        field.placeholderString =
            commandsOnly ? String(localized: "Run a command") : String(localized: "Files, agents, commands")
        let label = commandsOnly ? String(localized: "Commands") : String(localized: "Search")
        field.setAccessibilityLabel(label)
        (field.cell as? NSSearchFieldCell)?.searchButtonCell?.image = .symbol(
            commandsOnly ? "command" : "magnifyingglass", label)
        // The keys the palette knows, shown under the list because they're not written anywhere else.
        // "#" lists pull requests only while Issues gives it (`Contributions.quickPrefixes`).
        keys.stringValue =
            commandsOnly
            ? String(localized: "↑↓ Select    ↩ Run    ⌫ Everything")
            : app.extensions.all.quickPrefixes["#"] == nil
                ? String(localized: "↑↓ Select    ↩ Open    ⇧↩ Open in a Split    > Commands")
                : String(localized: "↑↓ Select    ↩ Open    ⇧↩ Open in a Split    > Commands    # Pull Requests")
        field.stringValue = query
        field.scope = commandsOnly ? String(localized: "Commands") : nil
        collect()
        filter()
    }

    /// Lists a setting's choices instead, with the one in effect ticked and selected. Looks (Appearance) are tried on
    /// as the selection moves, so you see the theme before keeping it.
    func pick(_ section: SettingsSection, _ spec: SettingSpec) {
        let store = app.settings, now = store.value(spec.key)
        choosing = Choosing(
            key: spec.key, saved: store.values[spec.key], tries: section.id == "appearance", query: field.stringValue)
        all = choices(spec).map { v, name in
            let (note, image) = spec.key == SettingKeys.theme.key ? self.themeLook(v.string ?? "") : ("", nil)
            return Item(
                kind: "Choice", icon: v.string == "ghostty" ? "terminal" : "", title: name, detail: note,
                action: { store.set(spec.key, v) },
                choice: v, checked: v == now, image: image)
        }
        field.placeholderString = "\(loc(section.title)) › \(loc(spec.title))"
        keys.stringValue =
            choosing?.tries == true
            ? String(localized: "↑↓ Try On    ↩ Keep    esc Back")
            : String(localized: "↑↓ Select    ↩ Choose    esc Back")
        field.stringValue = ""
        filter()
    }

    /// Leaves a setting's choices and puts back the value it had, so what was tried on goes away.
    func stopChoosing() {
        if let setting = choosing { app.settings.preview(setting.key, setting.saved) }
        choosing = nil
    }

    /// Tries the selected choice on while it's selected (looks only).
    private func tryOn() {
        guard let setting = choosing, setting.tries, rows.indices.contains(table.selectedRow),
            case .item(let it) = rows[table.selectedRow]
        else { return }
        app.settings.preview(setting.key, it.choice)
    }

    func build() {
        panel = QuickPanel(
            contentRect: NSRect(x: 0, y: 0, width: Metrics.quickOpenWidth, height: Self.tallest),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered, defer: false)
        panel.onNumber = { [weak self] n in self?.pickRecent(n) ?? false }
        panel.title = String(localized: "Open Quickly")   // hidden, but the Window menu and VoiceOver read it
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.hidesOnDeactivate = true
        // The panel goes when another window takes the keys. This is observed rather than delegated, so the shell
        // declares less for built-ins.
        NotificationCenter.default.addObserver(
            self, selector: #selector(panelResignedKey), name: NSWindow.didResignKeyNotification, object: panel)
        panel.isReleasedWhenClosed = false
        // The background is Spotlight's: Liquid Glass on macOS 26, and the popover material before. The panel's views
        // go in `effect`.
        let effect = NSView()
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Metrics.radiusXL
            glass.contentView = effect
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.contentView = glass
        } else {
            let material = NSVisualEffectView()
            material.material = .popover
            material.state = .active
            material.pin(effect)
            panel.contentView = material
        }
        field.font = .ui(TextSize.heading)
        field.focusRingType = .none
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(filterAction)
        let col = NSTableColumn(identifier: .init("i"))
        table.addTableColumn(col)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.style = .plain
        table.intercellSpacing.width = 0   // a cell starts at the list's edge, so the one left edge comes out even
        table.backgroundColor = .clear
        table.target = self
        table.action = #selector(clicked)   // ⇧-click: beside
        table.doubleAction = #selector(activate)
        let sv = NSScrollView()
        sv.documentView = table
        sv.hasVerticalScroller = true
        sv.drawsBackground = false
        let line = NSBox()
        line.boxType = .separator
        let top = NSBox()
        top.boxType = .separator   // under the field, which is the panel's top, not a box of its own
        for part in [field, top, sv, line, keys] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(part)
        }
        // The field, the rows, the headings and the keys start at one edge, `Metrics.inset` in: the list stands
        // `gapTight` in and a row's content `gapWide` in from it (PaletteCell), 6 pt inside the row's pill.
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: effect.topAnchor, constant: Metrics.inset + Metrics.gapTight),
            field.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: Metrics.inset),
            field.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -Metrics.inset),
            top.topAnchor.constraint(equalTo: field.bottomAnchor, constant: Metrics.gapWide),
            top.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            sv.topAnchor.constraint(equalTo: top.bottomAnchor, constant: Metrics.gap),
            sv.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: Metrics.gapTight),
            sv.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -Metrics.gapTight),
            sv.bottomAnchor.constraint(equalTo: line.topAnchor, constant: -Metrics.gapTight),
            line.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            // The keys' strip under the line, as tall as a section's title.
            line.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -Metrics.rowSection),
            keys.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: Metrics.inset),
            keys.centerYAnchor.constraint(equalTo: effect.bottomAnchor, constant: -Metrics.rowSection / 2)
        ])
    }

    private func pickRecent(_ number: Int) -> Bool {
        guard showingRecents, recents.indices.contains(number - 1), recents[number - 1].kind != "Group" else {
            return false
        }
        panel.floatAway()
        NSApp.mainWindow?.makeKeyAndOrderFront(nil)
        recents[number - 1].action()
        return true
    }

    /// Returns the shortcut of a menu item. An uppercase key equivalent means ⇧ too.
    static func shortcut(_ menuItem: NSMenuItem) -> String {
        var mods = KeySpec.Modifiers(menuItem.keyEquivalentModifierMask)
        if menuItem.keyEquivalent != menuItem.keyEquivalent.lowercased() { mods.insert(.shift) }
        return KeyBindings.display(KeySpec(key: menuItem.keyEquivalent, mods: mods))
    }

    @objc private func filterAction() { filter() }
    func controlTextDidChange(_ obj: Notification) {
        // A ">" first lists the commands, as in VS Code, matched against what follows it.
        if !commandsOnly, choosing == nil, own == nil, field.stringValue.hasPrefix(">") {
            commandsOnly = true
            list(query: String(field.stringValue.dropFirst()).trimmingCharacters(in: .whitespaces))
            return
        }
        filter()
    }

    func filter() {
        for task in [scoring, symbolLoad, prefixedLoad] { task?.cancel() }   // what was asked for before is dropped
        let typed = field.stringValue
        if let own {
            scoring = Task { [weak self] in
                let items = await own(typed)
                guard let self, !Task.isCancelled else { return }
                setRows(items, grouped: false)
            }
            return
        }
        let prefix = commandsOnly || choosing != nil ? nil : Prefix(typed)
        if let prefix {
            showingRecents = false
            if filterPrefix(prefix) { return }
        }
        var filesOnly: String?
        if case .files(let name)? = prefix { filesOnly = name }
        let query = filesOnly ?? typed
        let pool =
            filesOnly != nil
            ? [] : commandsOnly && choosing == nil ? all.filter { $0.kind == "Command" || $0.kind == "Setting" } : all
        if filesOnly != nil, query.isEmpty {
            setRows(files.paths.indices.prefix(200).map(fileItem), grouped: false)
            return
        }
        if !commandsOnly, choosing == nil,
            let (mark, rows) = app.extensions.all.quickPrefixes.first(where: { query.hasPrefix($0.key) })
        {
            listPrefixed(String(query.dropFirst(mark.count)), rows)
            return
        }
        if query.isEmpty {
            showingRecents = !commandsOnly && choosing == nil && !recents.isEmpty
            let used = commandsOnly && choosing == nil ? Self.recentlyUsed(pool) : []
            let ids = Set(used.map(Self.usedID))
            let rest = pool.filter {
                !ids.contains(Self.usedID($0))
            }
            setRows(
                showingRecents ? recents : used + Array(rest.prefix(200)),
                grouped: (!showingRecents && !commandsOnly && choosing == nil) || !used.isEmpty,
                heading: showingRecents ? "Recent" : nil)
        } else {
            showingRecents = false
            // Score off the main thread, because a big project's files take a while to score on every keystroke.
            let grouped = !commandsOnly && choosing == nil
            let keys = pool.count == all.count ? allKeys : pool.map(Self.key), fuzzy = grouped ? files.fuzzy : []
            let sections = grouped && filesOnly == nil   // a built-in's rows for any query come after these
            scoring = Task { [weak self] in
                let best = await Task.detached { Self.best(keys, query, files: fuzzy) }.value
                guard let self, !Task.isCancelled else { return }
                let own = best.map { $0 < pool.count ? pool[$0] : fileItem($0 - pool.count) }
                // Nothing found is said, as the line and symbol modes say theirs: an empty list looked unfinished.
                setRows(
                    own, grouped: grouped && !own.isEmpty, heading: own.isEmpty ? String(localized: "No matches") : nil)
                if sections { await addSections(query, after: own) }
            }
        }
    }

    struct Match: Sendable { let title: String, command: Bool }
    static func key(_ it: Item) -> Match { Match(title: it.title, command: it.kind == "Command") }
    /// Returns the 200 best matches for `q`, best first, as indices into `items` and then `files` (counted on from
    /// `items.count`). Files match by fuzzy path. Everything else matches by the words of its title, so "them" finds
    /// Color Theme, not random letters.
    nonisolated static func best(_ items: [Match], _ query: String, files: [ProjectFiles.FuzzyPath] = []) -> [Int] {
        let fq = ProjectFiles.fuzzyQuery(query)
        var scored = items.indices.compactMap { index in
            wordScore(items[index].title, query).map { (index, $0 + (items[index].command ? 2 : 0)) }
        }
        for (i, fuzzy) in files.enumerated() {
            if let score = ProjectFiles.fuzzyScore(fuzzy, fq) { scored.append((items.count + i, score)) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(200).map(\.0)
    }

    /// Sets the rows. While searching, the results come in groups under a heading, with the best match's group first.
    func setRows(_ items: [Item], grouped: Bool, heading: String? = nil) {
        if grouped {
            var order: [String] = [], byGroup: [String: [Item]] = [:]
            for it in items {
                let group = Self.group(it)
                if byGroup[group] == nil { order.append(group) }
                byGroup[group, default: []].append(it)
            }
            rows = order.flatMap { g in [Row.heading(g)] + (byGroup[g] ?? []).map(Row.item) }
        } else {
            rows = (heading.map { [Row.heading($0)] } ?? []) + items.map(Row.item)
        }
        table.reloadData()
        fitHeight()
        if let first = rows.firstIndex(where: { if case .item = $0 { true } else { false } }) {
            // A setting's choices open on the one in effect.
            let ticked =
                field.stringValue.isEmpty
                ? rows.firstIndex { if case .item(let it) = $0 { it.checked } else { false } } : nil
            table.selectRowIndexes([ticked ?? first], byExtendingSelection: false)
            table.scrollRowToVisible(ticked ?? 0)
        }
        tryOn()   // the same row index may hold another choice now, and no selection-change call comes
    }
    func tableViewSelectionDidChange(_ notification: Notification) { tryOn() }

    /// The tallest the panel grows; past it, the list scrolls.
    static let tallest: CGFloat = 460
    /// Makes the panel as tall as its rows, up to `tallest`. It grows and shrinks from its top edge, so the field stays
    /// where it is.
    func fitHeight() {
        guard let scroll = table.enclosingScrollView, let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let list = rows.isEmpty ? 0 : table.rect(ofRow: rows.count - 1).maxY
        let height = min(Self.tallest, panel.frame.height - scroll.frame.height + list)
        guard height != panel.frame.height else { return }
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }
}
