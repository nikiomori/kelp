import AppKit
import Core
import DesignKit
import KelpKit

/// The user's OpenBot bots at the sidebar's foot: a line of faces in OpenBot's order, each with its state on its corner
/// as a chat's logo has it. A click opens the bot's chat where you are. More than fit go on to a second line.
@MainActor
final class BotFaces: NSView {
    private let app: AppModel
    private var parts: [NSView] = []
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)

    private struct Seen: Equatable { let bots: [Bot], chats: [Session?], offers: Bool }

    init(app: AppModel) {
        self.app = app
        super.init(frame: .zero)
        height.isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Bots"))
        track(owner: self) { [app] in
            let bots = Bots.shown(app)
            return Seen(bots: bots, chats: bots.map { Bots.chat($0, app) }, offers: Bots.offersToConnect(app))
        } changed: { [weak self] in
            self?.show($0)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ seen: Seen) {
        let faces = parts.compactMap { $0 as? BotFace }
        if !seen.bots.isEmpty, faces.map(\.bot) == seen.bots {
            for (face, chat) in zip(faces, seen.chats) { face.follow(chat) }
            return
        }
        parts.forEach { $0.removeFromSuperview() }
        parts = zip(seen.bots, seen.chats).map { bot, chat in
            let face = BotFace(bot, app: app)
            face.follow(chat)
            return face
        }
        if seen.offers { parts = [connect()] }
        parts.forEach(addSubview)
        needsLayout = true
    }

    private func connect() -> NSView {
        let line = PointerButton(title: String(localized: "Connect Your Bots…"), image: .symbol("plus")) { [app] in
            Task { await Bots.connect(app) }
        }
        line.font = .ui(TextSize.row)
        line.bare = true
        line.tints = (.secondaryLabelColor, .labelColor)
        line.sizeToFit()
        return line
    }

    override func layout() {
        super.layout()
        let (places, tall) = Self.places(parts.map(\.frame.size), in: bounds.width)
        for (part, place) in zip(parts, places) {
            part.setFrameOrigin(NSPoint(x: place.x, y: tall - place.y - part.frame.height))
        }
        if height.constant != tall { height.constant = tall }
    }

    /// Where parts of these sizes go in lines `width` wide, from the top left, and how tall the lines are together.
    static func places(_ sizes: [NSSize], in width: CGFloat) -> (places: [NSPoint], height: CGFloat) {
        let gap = Metrics.gapWide, edge = 2 * Metrics.gapWide
        guard !sizes.isEmpty else { return ([], 0) }
        var x = edge, y = gap, line: CGFloat = 0
        let places = sizes.map { size in
            if x > edge, x + size.width > width - edge { (x, y, line) = (edge, y + line + gap, 0) }
            defer { (x, line) = (x + size.width + gap, max(line, size.height)) }
            return NSPoint(x: x, y: y)
        }
        return (places, y + line + gap)
    }
}

/// One bot's face.
@MainActor
final class BotFace: PointerButton {
    let bot: Bot
    private let app: AppModel
    private let face = AgentFace(side: TextSize.of(Metrics.iconSlot))

    init(_ bot: Bot, app: AppModel) {
        (self.bot, self.app) = (bot, app)
        super.init(frame: face.frame)
        bare = true
        face.image = app.catalog.icon(bot.agent, size: face.frame.width)
        addSubview(face)
        onClick = { Bots.open(bot, app) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Never: the mark stands past the face's corner, and a button of AppKit's cuts off what does.
    override var clipsToBounds: Bool {
        get { false }
        set {}
    }

    /// The picture is the button's, not a view of its own to click.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func follow(_ chat: Session?) {
        face.mark.status = chat.flatMap { $0.shownStatus == .working ? .working : $0.cornerStatus }
        if let chat { face.mark.follow(chat) }
        face.cut()
        toolTip = Bots.tip(bot, chat)
        setAccessibilityLabel(toolTip)
    }

    override func menu(for event: NSEvent) -> NSMenu? { Bots.menu(bot, app) }
}
