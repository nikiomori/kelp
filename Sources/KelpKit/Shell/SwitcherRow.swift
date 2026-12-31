import AppKit
import Core
import DesignKit

/// A ⌃Tab row, drawn like the sidebar's rows in a card: status | icon | name · where, with one line of what is there
/// under it, and then when, and the number that picks it. With nothing to say under the name, it takes one line.
@MainActor
struct SwitcherRow {
    var mark: StatusMark?
    var icon = NSImageView()
    var name: NSAttributedString
    var detail: NSAttributedString?
    var ci: NSView?
    var when = ""
    var spoken: [String] = []
    /// Whether the rows have a column for the state of an agent: a web page has none.
    var hasMark = true

    /// The row for a workspace. It shows the workspace's agent that matters most (what it asks, does or did), with the
    /// folder's changes and pull request.
    static func workspace(_ worktree: Worktree, app: AppModel) -> SwitcherRow {
        let lead = app.lead(in: worktree.id)
        // A chat with no project goes by the chat's name, as its sidebar row does, because its folder has no branch
        // worth saying.
        let loose = NoProject.holds(app.repo(worktree.repoId))
        let title =
            loose
            ? lead.map(app.catalog.displayName) ?? worktree.displayName
            : app.groupName(worktree) ?? app.projectName(worktree.repoId) ?? worktree.displayName
        // The place is the project for a group, and the branch for a branch's folder, but never the name again.
        var place: [String] = []
        for part in [app.projectName(worktree.repoId), loose ? nil : worktree.branch]
        where part.map({ $0 != title && $0 != worktree.displayName && !place.contains($0) }) == true {
            place.append(part ?? "")
        }
        let folder = app.gitFolder(of: worktree.id)
        let badges = [
            folder.flatMap { GitFolders.changes(app.gitState.stats($0.id), compact: true) },
            folder.flatMap { app.extensions.all.ci?.pr($0.id)?.title }
        ].compactMap { $0 }
        let said = lead.flatMap { $0.rowLine(mode: "always", children: app.children(of: $0.id), asks: app.asks) }
        var row = SwitcherRow(name: Self.name(title, place: place, badges: said == nil ? badges : []))
        if let lead {
            let mark = StatusMark(.menu)   // as Quick Open's rows have it
            mark.status = lead.shownStatus
            mark.unread = app.liveChats(in: worktree.id).contains { $0.shownStatus == lead.shownStatus && $0.unread }
            mark.follow(lead)
            mark.announces = false   // the row's label says the state
            row.mark = mark
            row.when = shortAgo(lead.since)
        }
        if let said { row.detail = Self.detail(prefix: said.prefix, said.text, badges: badges) }
        row.icon.image = .symbol("folder")
        if let project = app.repo(worktree.repoId) { ProjectIcon.show(project.path, in: row.icon, app: app) }
        if let state = folder.flatMap({ app.extensions.all.ci?.row($0.id) }), let ci = app.extensions.all.ci?.mark() {
            _ = ci.show(state, false)
            row.ci = ci.view
        }
        row.spoken = [title] + place + [said.map { (($0.prefix?.0).map { $0 + " " } ?? "") + $0.text } ?? "", row.when]
        return row
    }

    /// The row for a server's page. It shows the server's load, as the server's header in the sidebar reads it.
    static func server(_ host: String, app: AppModel) -> SwitcherRow {
        let stats = app.latest(HostEvent.self, host)?.stats
        let load: String? =
            stats.map { stats in
                guard stats.connected else { return stats.error ?? String(localized: "Not connected") }
                return [
                    stats.cpu.map { String(localized: "CPU \(Int($0.rounded()))%") },
                    HostStats.percent(stats.memory, stats.memoryTotal).map { String(localized: "Memory \($0)%") },
                    HostStats.percent(stats.disk, stats.diskTotal).map { String(localized: "Disk \($0)%") }
                ].compactMap { $0 }.joined(separator: " · ")
            }
        var row = SwitcherRow(name: Self.name(host, place: [String(localized: "Server")], badges: []))
        row.icon.image = .symbol("server.rack")
        row.icon.contentTintColor = .secondaryLabelColor
        row.detail = load.flatMap { $0.isEmpty ? nil : Self.detail(prefix: nil, $0, badges: []) }
        row.spoken = [host, String(localized: "Server"), load ?? ""]
        return row
    }

    /// The row for a screen that belongs to no project (Agents Overview): its icon and its name.
    static func screen(_ uri: String, app: AppModel) -> SwitcherRow? {
        guard let look = app.extensions.ownScreen(uri) else { return nil }
        var row = SwitcherRow(name: Self.name(look.title, place: [], badges: []))
        row.icon.image = look.icon
        row.icon.contentTintColor = .secondaryLabelColor
        row.spoken = [look.title]
        return row
    }

    /// The row for one of the browser's tabs: its site's icon, its name, and the site.
    static func tab(_ name: String, site: String, icon: NSImage) -> SwitcherRow {
        var row = SwitcherRow(name: Self.name(name, place: site.isEmpty || site == name ? [] : [site], badges: []))
        row.icon.image = icon
        row.spoken = [name, site]
        row.hasMark = false
        return row
    }

    /// "Kelp · main · +3 −1": the name, then where it is and what's changed, quieter.
    private static func name(_ title: String, place: [String], badges: [NSAttributedString]) -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: title,
            attributes: [.font: NSFont.ui(TextSize.body), .foregroundColor: NSColor.labelColor])
        let quiet: [NSAttributedString.Key: Any] = [
            .font: NSFont.ui(TextSize.row), .foregroundColor: NSColor.secondaryLabelColor
        ]
        for part in place { text.append(NSAttributedString(string: " · " + part, attributes: quiet)) }
        for badge in badges {
            text.append(NSAttributedString(string: " · ", attributes: quiet))
            text.append(badge)
        }
        return text
    }

    /// "Asks: which runner? · +40 −8 · #71": the agent's line as the sidebar says it, then the folder's badges.
    private static func detail(prefix: (String, NSColor)?, _ said: String, badges: [NSAttributedString])
        -> NSAttributedString
    {
        let font = NSFont.ui(TextSize.caption)
        let text = NSMutableAttributedString()
        if let (word, color) = prefix {
            text.append(NSAttributedString(string: word + " ", attributes: [.font: font, .foregroundColor: color]))
        }
        text.append(
            NSAttributedString(string: said, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
        for badge in badges {
            text.append(
                NSAttributedString(
                    string: " · ", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
            text.append(badge)
        }
        return text
    }

    /// Makes the row's view. `number` 1–9 is the key that picks it. `here` marks the screen you're on, which is dimmed
    /// and says so.
    func view(number: Int, here: Bool) -> NSView {
        let slot = NSView()   // with no agent there's no mark, but its column stays, so the icons line up
        if let mark { slot.pin(mark) }
        let side = Metrics.iconLarge
        let fixed = [
            slot.widthAnchor.constraint(equalToConstant: side), slot.heightAnchor.constraint(equalToConstant: side),
            icon.widthAnchor.constraint(equalToConstant: Metrics.iconMenu),
            icon.heightAnchor.constraint(equalToConstant: Metrics.iconMenu)
        ]
        NSLayoutConstraint.activate(fixed)
        let text = NSStackView(views: [Self.label(name)] + (detail.map { [Self.label($0)] } ?? []))
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = Metrics.lineGap
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        let shownWhen = here ? String(localized: "Current") : when
        let time = Self.label(Self.quiet(shownWhen))
        // A long name truncates, not the time.
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        // The key's digit is a hint beside the row, as ⌘P is in the search pill.
        let key = NSTextField.keyHint((1...9).contains(number) && !here ? "\(number)" : "")
        key.alignment = .center
        key.widthAnchor.constraint(equalToConstant: side).isActive = true   // so the numbers line up, and the times
        let line = NSStackView(views: (hasMark ? [slot] : []) + [icon, text] + (ci.map { [$0] } ?? []) + [time, key])
        line.distribution = .fill
        line.spacing = Metrics.gapWide
        line.alignment = .centerY
        line.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.gapWide, bottom: 0, right: Metrics.gap)
        line.heightAnchor.constraint(
            equalToConstant: TextSize.of(detail == nil ? Metrics.rowMenu : Metrics.rowTwoLine)
        ).isActive = true
        line.wantsLayer = true
        line.layer?.cornerRadius = Metrics.radiusSM
        line.layer?.cornerCurve = .continuous
        if here { line.alphaValue = Metrics.tabDim }
        line.setAccessibilityElement(true)
        line.setAccessibilityLabel((spoken + (here ? [shownWhen] : [])).filter { !$0.isEmpty }.joined(separator: ", "))
        return line
    }

    /// The row's time ("2m", "Current"), secondary because it is the only copy of when.
    private static func quiet(_ text: String) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [.font: NSFont.uiDigits(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor])
    }

    private static func label(_ text: NSAttributedString) -> NSTextField {
        let styled = NSMutableAttributedString(attributedString: text)
        styled.addAttribute(
            .paragraphStyle, value: NSParagraphStyle.truncatingTail, range: NSRange(location: 0, length: styled.length))
        let field = NSTextField(labelWithAttributedString: styled)
        field.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
}

/// The switcher's card: its rows (at most nine before they scroll), and the key hints under them while they're new.
@MainActor
final class SwitcherCard: NSView {
    init(rows: [NSView], hint: String?, maxHeight: CGFloat) {
        super.init(frame: .zero)
        let list = NSStackView()
        list.orientation = .vertical
        list.spacing = Metrics.lineGap
        list.alignment = .leading
        list.edgeInsets = NSEdgeInsets(top: Metrics.gap, left: Metrics.gap, bottom: Metrics.gap, right: Metrics.gap)
        for row in rows {
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -2 * Metrics.gap).isActive = true
        }
        list.widthAnchor.constraint(equalToConstant: Metrics.switcherWidth).isActive = true
        let doc = FlippedView()
        doc.pin(list)
        // The pointer selects rows (its moves reach the monitor even though the panel never becomes key).
        doc.addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: doc))
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay   // a legacy scroller would take the rows' right edge
        scroll.documentView = doc
        doc.translatesAutoresizingMaskIntoConstraints = false
        let nine = 9 * (TextSize.of(Metrics.rowTwoLine) + Metrics.lineGap) + 2 * Metrics.gap
        NSLayoutConstraint.activate([
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            scroll.widthAnchor.constraint(equalToConstant: Metrics.switcherWidth),
            scroll.heightAnchor.constraint(equalToConstant: min(list.fittingSize.height, nine, maxHeight))
        ])
        let column = NSStackView(views: [scroll])
        column.orientation = .vertical
        column.spacing = 0
        if let hint {
            let keys = NSTextField(labelWithString: hint)
            keys.font = .ui(TextSize.caption)
            keys.textColor = .tertiaryLabelColor
            column.addArrangedSubview(keys)
            column.edgeInsets.bottom = Metrics.gapWide
        }
        // The card's ground, as Quick Open has, as both are a panel to go somewhere from. Its window casts the shadow.
        pin(FloatingCard.ground(column, radius: Metrics.radiusXL))
    }
    required init?(coder: NSCoder) { fatalError() }
}
