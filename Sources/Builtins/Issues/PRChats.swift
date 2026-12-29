import AppKit
import Core
import DesignKit
import KelpKit

/// The agents on a pull request: the chats in its folder, whoever started them (Fix with Agent, Review with Agent, a
/// task, or the user), drawn as the sidebar draws a chat: its logo with its state in the corner, then its name in the
/// sidebar's ink.
@MainActor
enum PRChats {
    /// The live agent chats in `folder`, the one that needs you most first.
    static func on(_ folder: Worktree?, _ app: AppModel) -> [Session] {
        guard let folder else { return [] }
        return pressing(app.sessions.filter { $0.worktreeId == folder.id && isLive($0) })
    }
    static func isLive(_ chat: Session) -> Bool { chat.isAgent && chat.status != .exited }

    /// Asks, then failed, then done and not looked at, then working, then the rest; in their own order within each.
    static func pressing(_ chats: [Session]) -> [Session] {
        let rank: (Session) -> Int = {
            switch $0.shownStatus {
            case .waiting: 0
            case .error: 1
            case .working: 3
            default: $0.cornerStatus != nil ? 2 : 4
            }
        }
        return chats.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// The ink of a chat's name, as the sidebar has it: orange when it asks, red when it failed, full ink when it has
    /// news or works (under the light), grey for the rest.
    static func ink(_ chat: Session) -> NSColor {
        switch chat.shownStatus {
        case .waiting: .textOrange
        case .error: .textRed
        case .working: .labelColor
        default: chat.cornerStatus != nil ? .labelColor : .secondaryLabelColor
        }
    }

    /// The first chat's logo and name, the light over the name while it works, and "+n" for the others. `size` is the
    /// words' size; the logo is as tall as they are.
    static func view(_ chats: [Session], _ app: AppModel, size: CGFloat) -> NSView? {
        guard let chat = chats.first else { return nil }
        let side = TextSize.of(size)
        let face = AgentFace(side: side)
        face.image = chat.agent.flatMap { app.catalog.icon($0, size: side) } ?? .symbol("person.crop.circle")
        face.mark.status = chat.cornerStatus
        face.mark.follow(chat)
        face.cut()
        face.toolTip = app.catalog.name(chat.agent)
        NSLayoutConstraint.activate([
            face.widthAnchor.constraint(equalToConstant: side), face.heightAnchor.constraint(equalToConstant: side)
        ])
        let name = LitLabel(labelWithString: app.catalog.displayName(chat))
        name.font = .ui(size)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.ink = ink(chat)
        name.working = chat.shownStatus == .working
        var views: [NSView] = [face, name]
        if chats.count > 1 {
            views.append(
                NSTextField.label(
                    String(localized: "+\(chats.count - 1)"), font: .ui(size), color: .secondaryLabelColor))
        }
        let line = Words(views: views)
        line.spacing = Metrics.gapTight
        line.setAccessibilityElement(true)
        line.setAccessibilityLabel("\(app.catalog.name(chat.agent)), \(chat.statusWords): \(name.stringValue)")
        return line
    }

    /// Go to Chat, to the chat that needs you most, when an agent is on the PR.
    static func addGoTo(_ menu: NSMenu, _ chats: [Session], _ app: AppModel) {
        guard let id = chats.first?.id else { return }
        menu.add(String(localized: "Go to Chat")) { app.workbench.focus(session: id) }
    }

    /// What tells two showings of the chats apart, so a list or a bar draws them again only when it changes.
    static func look(_ chats: [Session], _ app: AppModel) -> [String] {
        chats.map { "\($0.id) \($0.shownStatus) \($0.unread) \(app.catalog.displayName($0))" }
    }
    /// All that `view` draws `chats` from but the catalog's name and logo for the agent: `look`, then what the first
    /// one's mark shows and VoiceOver says.
    static func facts(_ chats: [Session], _ app: AppModel) -> [String] {
        guard let chat = chats.first else { return [] }
        return look(chats, app) + [chat.cornerStatus?.rawValue ?? "", "\(chat.limitHit != nil)", chat.statusWords]
    }

    /// The chat's words over a button or a row: the click goes to what is under them.
    private final class Words: NSStackView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
