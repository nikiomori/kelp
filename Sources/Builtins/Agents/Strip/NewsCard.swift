// What the agents finished while the user was at a web page, told once they pause: a card beside the first chat's icon.
import AppKit
import Core
import DesignKit
import KelpKit

/// It goes on Later, on a click anywhere else, or with Kelp behind another app. Every chat it names keeps its mark.
@MainActor
final class NewsCard {
    private let app: AppModel
    private(set) var panel: StripPanel?
    private var wentOn: WentOn?
    /// How many chats it names. The others are counted.
    private static let most = 3

    init(_ app: AppModel) { self.app = app }

    /// Tells what the chats did, after a video the user `watched` or another pause. False while a question shows, which
    /// comes first.
    func tell(_ chats: [Session], watched: Bool) -> Bool {
        guard app.workbench.answering == nil, let first = chats.first,
            let icon = app.workbench.iconOnScreen(first.id)
        else { return false }
        close()
        let title = watched ? String(localized: "While you watched") : String(localized: "Meanwhile")
        let more = chats.count - Self.most
        let lines = chats.prefix(Self.most).map(line) + (more > 0 ? [String(localized: "and \(more) more")] : [])
        let shown = StripPanel.floating(content(title, lines, first), radius: Metrics.radiusXL, fullScreen: true)
        panel = shown
        shown.stand(beside: icon, over: app.workbench.windowContent?.window)
        wentOn = WentOn { [weak self] in self?.close() }
        Banner.speak(([title] + lines).joined(separator: ". "))
        return true
    }

    private func line(_ chat: Session) -> String {
        let said =
            chat.status == .error
            ? String(localized: "Failed: \(chat.summary)")
            : chat.summary.isEmpty ? String(localized: "Ready for review") : chat.summary
        return "\(app.catalog.displayName(chat)): \(said)"
    }

    private func content(_ title: String, _ lines: [String], _ first: Session) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .ui(TextSize.body, weight: .semibold)
        let wide = StripCard.width - 2 * Metrics.inset
        let said = lines.map { line in
            let label = NSTextField(wrappingLabelWithString: line)
            label.font = .ui(TextSize.row)
            label.maximumNumberOfLines = 2
            label.cell?.truncatesLastVisibleLine = true
            label.preferredMaxLayoutWidth = wide
            return label
        }
        let look = CardButton(String(localized: "Look at It")) { [weak self] in
            self?.close()
            self?.app.workbench.focus(session: first.id)
        }
        look.fillItself()
        let foot = NSStackView(views: [
            CardLink(String(localized: "Later")) { [weak self] in self?.close() }, NSView(), look
        ])
        let stack = NSStackView(views: [heading] + said + [foot])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gapWide
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.inset)
        foot.widthAnchor.constraint(equalToConstant: wide).isActive = true
        stack.widthAnchor.constraint(equalToConstant: StripCard.width).isActive = true
        return stack
    }

    func close() {
        panel?.fadeOut()
        (panel, wentOn) = (nil, nil)
    }
}
