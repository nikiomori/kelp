import AppKit
import Core
import DesignKit
import WorkbenchKit

/// What the chats' list says while it is out of the window beside a page, after the sidebar's button: how many agents
/// work, or the name of the one that asks. A click goes there. With nothing going on, it isn't there.
@MainActor
final class AgentsPill: PointerControl {
    /// What it says, and the chat a click goes to.
    struct Said: Equatable {
        var next: Session, words: String, more = 0

        @MainActor init?(_ app: AppModel) {
            let tab = app.workbench.focusedTab ?? "", here = TabURI.scheme(tab) == "session" ? TabURI.body(tab) : nil
            let asks = AttentionQueue(app).sessions.filter { $0.shownStatus != .done }
            let counts = SummaryCounts(chats: app.sessions, done: []), works = counts[.working] + counts[.quiet]
            let list = asks.isEmpty ? works : asks
            guard let next = AttentionQueue.next(in: list, after: here) ?? list.first else { return nil }
            self.next = next
            if asks.isEmpty {
                words = String(localized: "\(works.count) working")
            } else {
                (words, more) = (app.catalog.displayName(next), asks.count - 1)
            }
        }
    }
    /// About twenty-four letters of a name, as the branch in the bar has.
    private static let most: CGFloat = 180
    private let app: AppModel, mark = StatusMark(.row)
    private let words = NSTextField(labelWithString: ""), more = NSTextField(labelWithString: "")
    private let content = NSStackView()
    private(set) var said: Said?
    /// Whether the list is out of sight beside a page. The pill comes and goes with the list, and by itself, in a
    /// motion of its own, as agents begin and end; the window makes room for it (`onShow`).
    var isWanted = false { didSet { if isWanted != oldValue { show(byItself: false) } } }
    var onShow: (_ on: Bool, _ byItself: Bool) -> Void = { _, _ in }, onWidth: () -> Void = {}

    init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        isHidden = true
        restFill = .fillRest
        layer?.cornerRadius = Metrics.radiusMD
        mark.announces = false
        words.lineBreakMode = .byTruncatingTail
        for part in [mark, words, more] { content.addArrangedSubview(part) }
        content.spacing = Metrics.gap
        content.setCustomSpacing(Metrics.iconGap, after: words)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let height = heightAnchor.constraint(equalToConstant: TextSize.barCapsule)
        NSLayoutConstraint.activate([
            height, words.widthAnchor.constraint(lessThanOrEqualToConstant: Self.most),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.inset),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.inset)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        track(owner: self) {
            app.themes.chromeText
        } changed: { [weak self] _ in
            height.constant = TextSize.barCapsule
            self?.show()
        }
        track(owner: self) {
            Said(app)
        } changed: { [weak self] in
            self?.said = $0
            self?.show()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ size: NSSize) {
        let was = frame.width
        super.setFrameSize(size)
        if size.width != was { onWidth() }
    }
    override func clicked() { if let said { app.workbench.focus(session: said.next.id) } }

    private func show(byItself: Bool = true) {
        if isWanted, let said { say(said) }
        let on = isWanted && said != nil
        guard on == isHidden else { return }
        if byItself { crossfade(Motion.appear) }
        isHidden = !on
        onShow(on, byItself)
        content.needsLayout = true   // its words, set while it was hidden, have no width yet
    }
    private func say(_ said: Said) {
        let next = said.next, asks = next.shownStatus != .working
        if words.stringValue != said.words { words.crossfade() }
        words.stringValue = said.words
        more.stringValue = said.more > 0 ? "+\(said.more)" : ""
        more.isHidden = said.more == 0
        for label in [words, more] { label.font = .ui(TextSize.row, weight: .medium) }
        words.textColor = !asks ? .labelColor : next.shownStatus == .error ? SidebarInk.failed : SidebarInk.asks
        more.textColor = .secondaryLabelColor
        mark.status = next.shownStatus
        mark.follow(next)
        let label =
            !asks
            ? said.words
            : next.shownStatus == .error
                ? String(localized: "\(said.words) failed") : String(localized: "\(said.words) asks")
        setAccessibilityLabel(label)
        toolTip = label
    }
}
