import AppKit
import Core
import DesignKit
import KelpKit

/// The card a commit shows while the pointer rests on its row, in place of a tooltip. It has the whole subject and
/// body, who made the commit and when, how big the change is, the hash to copy, and buttons to open its
/// changes, check it out, or show the commit's menu. It stays while the pointer is on it.
@MainActor
final class CommitCard {
    private let card = HoverPopover()
    private var shown: String?
    private var details: [String: CommitDetails] = [:]
    private var pictures: [String: NSImage] = [:]
    /// Loads the daemon's details of a commit; without them the card shows what the graph knows.
    var load: (@MainActor (String) async -> CommitDetails?)?
    /// Loads the author's picture from the project's forge, by email; without one the card keeps the initial.
    var picture: (@MainActor (String) async -> NSImage?)?
    /// What a button in the card asks for. The card goes first, except for the menu, which it holds.
    var onAction: (@MainActor (GraphCommit, CommitCardView.Action) -> Void)?
    /// The commit's menu, which a right-click on the card opens (Copy Message among it); on its words, their own menu.
    var menu: (@MainActor (GraphCommit) -> NSMenu)?
    /// The remote branches, whose labels get a cloud.
    var remotes: Set<String> = []

    init() {
        card.onClose = { [weak self] in self?.shown = nil }
    }

    /// Called when the pointer came onto or left a commit's row. A card already up moves to another row only once the
    /// pointer rests there: the card is taller than a row, and the way to its buttons crosses other rows.
    func hover(_ on: Bool, commit graphCommit: GraphCommit, pushed: Bool?, place: CommitPlace, over row: NSView) {
        guard on else {
            card.closeSoon(unlessInside: true)   // on the way to the card, or in it: it stays
            return
        }
        guard !(card.isShown && shown == graphCommit.hash) else {
            card.cancel()
            return
        }
        let loading = Task { await detailsOf(graphCommit.hash) }
        card.open(patientWhileShown: true) { [weak self] in
            let loaded = await loading.value
            guard !Task.isCancelled, let self, row.window != nil else { return }
            self.show(graphCommit, details: loaded, pushed: pushed, place: place, over: row)
        }
    }

    func close() { card.close() }

    private func detailsOf(_ hash: String) async -> CommitDetails? {
        if let known = details[hash] { return known }
        let loaded = await load?(hash)
        details[hash] = loaded
        return loaded
    }

    private func show(
        _ commit: GraphCommit, details commitDetails: CommitDetails?, pushed: Bool?, place: CommitPlace,
        over row: NSView
    ) {
        let email = commitDetails?.email.lowercased() ?? ""
        let view = CommitCardView(
            commit, details: commitDetails, pushed: pushed, place: place, remotes: remotes, picture: pictures[email])
        view.onInside = { [weak self] inside in
            if inside { self?.card.cancel() } else { self?.card.closeSoon(unlessInside: true) }
        }
        view.onAction = { [weak self] action in
            if case .menu = action {} else { self?.close() }
            self?.onAction?(commit, action)
        }
        view.menu = menu?(commit)
        let vc = NSViewController()
        vc.view = view
        vc.preferredContentSize = view.fittingSize
        shown = commit.hash
        card.show(vc, relativeTo: row.bounds, of: row, edge: .minX)
        guard !email.isEmpty, pictures[email] == nil else { return }
        Task { [weak self, weak view] in
            guard let img = await self?.picture?(email) else { return }
            self?.pictures[email] = img
            guard self?.shown == commit.hash, let avatar = view?.avatar else { return }
            avatar.crossfade()   // the initial dissolves into the picture
            avatar.image = img
        }
    }
}

/// The card's content: the type and scope, the subject with its branches and tags under it, the body, then who and
/// when, how big, the hash, and the commit's actions.
final class CommitCardView: NSView {
    /// What the card's buttons ask for: the commit's changes, a check-out, or the menu at the ⋯ button.
    enum Action {
        case open, checkOut, menu(NSView)
    }
    var onInside: ((Bool) -> Void)?
    var onAction: ((Action) -> Void)?
    static let width = Metrics.popoverWide
    /// The author's picture, or the author's initial until it comes (or when the forge has none).
    let avatar = NSImageView()

    init(
        _ commit: GraphCommit, details commitDetails: CommitDetails?, pushed: Bool?, place: CommitPlace = .branch,
        remotes: Set<String> = [], picture: NSImage?
    ) {
        super.init(frame: .zero)
        // The card is never key, because it would take focus from the editor. So the pointer is tracked while the
        // app is in the back too.
        trackPointer(.activeAlways)
        let size = TextSize.of(18)
        avatar.image = picture ?? IconTile.person(commit.author, size: size)
        avatar.imageScaling = .scaleProportionallyUpOrDown
        avatar.wantsLayer = true
        avatar.layer?.cornerRadius = size / 2
        avatar.layer?.masksToBounds = true
        avatar.setAccessibilityElement(false)   // the author's name follows it
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: size), avatar.heightAnchor.constraint(equalToConstant: size)
        ])
        let subject = CommitSubject(commit.subject)
        var rows: [NSView] = []
        if let head = Self.header(
            subject, merge: commit.parents.count > 1, unpushed: pushed == false, pull: CommitCell.pullWords(place))
        {
            rows.append(head)
        }
        let title = Self.text(
            subject.text, font: .ui(TextSize.heading, weight: .semibold), color: .labelColor, lines: 4)
        if subject.breaking {   // a breaking change gets a grey "!" before the words, as in the row
            let breakingTitle = NSMutableAttributedString(
                string: "! ",
                attributes: [
                    .font: NSFont.ui(TextSize.heading, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor
                ])
            breakingTitle.append(
                NSAttributedString(
                    string: subject.text,
                    attributes: [
                        .font: NSFont.ui(TextSize.heading, weight: .semibold), .foregroundColor: NSColor.labelColor
                    ]))
            title.attributedStringValue = breakingTitle
            title.setAccessibilityLabel(String(localized: "Breaking change") + ": " + subject.text)
        }
        rows.append(title)
        // The branches and tags stand right under the subject, in their lane's colour, as the graph shows them.
        let refs = CommitCell.labels(commit.refs, remotes: remotes)
        let badges = NSStackView(views: refs.prefix(4).map { Badge($0, ink: commit.ink) } + [NSView()])
        badges.spacing = Metrics.gapWide
        if !refs.isEmpty { rows.append(badges) }
        if let body = commitDetails?.body, !body.isEmpty {
            rows.append(
                Self.text(CommitSubject.reflow(body), font: .ui(TextSize.row), color: .secondaryLabelColor, lines: 12))
        }
        rows.append(Self.meta(commit, avatar: avatar))
        rows.append(Self.footer(commit, details: commitDetails))
        rows.append(actions())
        let stack = NSStackView.column(rows, spacing: Metrics.gapWide)
        if !refs.isEmpty { stack.setCustomSpacing(Metrics.gap, after: title) }
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.inset)   // a popover's 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate(
            rows.map { $0.widthAnchor.constraint(equalToConstant: Self.width - 2 * Metrics.inset) } + [
                stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor),
                widthAnchor.constraint(equalToConstant: Self.width)
            ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { onInside?(true) }
    override func mouseExited(with event: NSEvent) { onInside?(false) }

    /// The header: the type's mark, "fix · daemon" and "↑ Not pushed yet", or "↓ On origin, not pulled yet" (`pull`).
    /// Nil for a plain subject that's on the remote and in the branch.
    private static func header(_ subject: CommitSubject, merge: Bool, unpushed: Bool, pull: String?) -> NSView? {
        var views: [NSView] = []
        if let mark = CommitCell.mark(subject, merge: merge) {
            let icon = SectionList.symbol(mark)()
            let kind =
                subject.type.map { [$0, subject.scope].compactMap { $0 }.joined(separator: " · ") }
                ?? String(localized: "Merge commit")
            views += [icon, label(kind, font: .ui(TextSize.caption))]
        }
        // The type and scope resist squeezing, so "Not pushed yet" gives way first.
        for v in views { v.setContentCompressionResistancePriority(.init(760), for: .horizontal) }
        if unpushed {
            let up = NSImageView(image: .symbol("arrow.up"))
            up.symbolConfiguration = .chrome(Metrics.iconTiny)
            up.contentTintColor = .secondaryLabelColor
            views += [NSView(), up, label(String(localized: "Not pushed yet"), font: .ui(TextSize.caption))]
        }
        if let pull {
            let down = NSImageView(image: .symbol("arrow.down"))
            down.symbolConfiguration = .chrome(Metrics.iconTiny)
            down.contentTintColor = .secondaryLabelColor
            views += [NSView(), down, label(pull, font: .ui(TextSize.caption))]
        }
        guard !views.isEmpty else { return nil }
        let row = NSStackView(views: views)
        row.spacing = Metrics.gap
        return row
    }

    /// Open Changes, the card's one main action, then Check Out… and the commit's menu under ⋯.
    private func actions() -> NSView {
        let open = ClosureButton(title: String(localized: "Open Changes")) { [weak self] in self?.onAction?(.open) }
        NSButton.primary(open)   // the card's one main action
        open.controlSize = .small
        let checkOut = TextButton(String(localized: "Check Out…")) { [weak self] in self?.onAction?(.checkOut) }
        weak var more: IconButton?
        let menu = IconButton(.symbol("ellipsis.circle"), tip: String(localized: "More Actions")) { [weak self] in
            if let more { self?.onAction?(.menu(more)) }
        }
        more = menu
        let row = NSStackView(views: [open, checkOut, menu, NSView()])
        row.spacing = Metrics.gap
        return row
    }

    /// The author's picture and "Nikolay · 3h ago · Oct 22, 8:17 PM".
    private static func meta(_ commit: GraphCommit, avatar: NSView) -> NSView {
        let date = Date(timeIntervalSince1970: commit.date), age = Date().timeIntervalSince(date)
        let ago = age < 60 ? String(localized: "now") : String(localized: "\(shortSpan(age)) ago")
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        let when = date.formatted(
            sameYear
                ? .dateTime.month(.abbreviated).day().hour().minute()
                : .dateTime.month(.abbreviated).day().year().hour().minute())
        let author = label(commit.author, font: .ui(TextSize.caption))
        author.textColor = .labelColor   // who, in ink; when, in grey
        author.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        let row = NSStackView(views: [
            avatar, author, label("· \(ago) · \(when)", font: .ui(TextSize.caption)), NSView()
        ])
        row.spacing = 4
        row.setCustomSpacing(6, after: avatar)
        return row
    }

    /// "4 files +31 −11" and the short hash, which copies the whole hash.
    private static func footer(_ commit: GraphCommit, details: CommitDetails?) -> NSView {
        var views: [NSView] = []
        if let details, details.files > 0 {
            views.append(label(String(localized: "\(details.files) files"), font: .uiDigits(TextSize.caption)))
            if details.added + details.removed > 0 {
                views.append(
                    NSTextField(
                        labelWithAttributedString: GitFolders.changes(added: details.added, removed: details.removed)))
            }
        }
        let row = NSStackView(views: views + [NSView(), hashButton(commit.hash)])
        row.spacing = Metrics.gap
        return row
    }

    /// The short hash, a grey word with a dotted line under it, no plate: a click copies the whole hash and it says
    /// "Copied" for a moment. Under the pointer it goes to full ink, as a grey word in the sidebar does.
    static func hashButton(_ whole: String) -> PointerButton {
        let hash = String(whole.prefix(7))
        weak var button: PointerButton?
        let copy = PointerButton(title: hash) {
            copyText(whole)
            button?.crossfade()
            button?.title = String(localized: "Copied")
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.linger) {
                button?.crossfade()
                button?.title = hash
            }
        }
        button = copy
        copy.bare = true
        copy.font = .uiMono(TextSize.caption)
        copy.tints = (.secondaryLabelColor, .labelColor)
        copy.dotted = true
        copy.toolTip = String(localized: "Copy Commit Hash")
        return copy
    }

    private static func label(_ string: String, font: NSFont) -> NSTextField {
        NSTextField.label(string, font: font, color: .secondaryLabelColor)
    }

    private static func text(_ string: String, font: NSFont, color: NSColor, lines: Int) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.font = font
        field.textColor = color
        field.isSelectable = true   // a part of the message can be selected and copied (⌘C, or its right-click)
        field.maximumNumberOfLines = lines
        field.cell?.truncatesLastVisibleLine = true
        field.preferredMaxLayoutWidth = width - 2 * Metrics.inset
        return field
    }
}
