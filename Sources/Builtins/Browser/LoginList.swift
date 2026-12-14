import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// What the list under a login field offers, and which row the keys are on.
@MainActor @Observable
final class LoginChoices {
    enum Row: Hashable {
        case account(BrowserPasswords.Entry), strong(String), all
    }
    /// Another site's frame that the field is in, and the page around it.
    struct Frame: Equatable { let site: String, page: String }
    let rows: [Row], frame: Frame?
    var chosen = 0

    init(_ rows: [Row], in frame: Frame? = nil) { (self.rows, self.frame) = (rows + [.all], frame) }
    func move(by offset: Int) { chosen = (chosen + offset + rows.count) % rows.count }
}

/// The list under a login field. It is Kelp's own window over the page, so the page can't cover it, read it or press
/// it. The page keeps the keys; ↑ ↓ Return and Esc go to the list while it is open, and any other key closes it.
@MainActor
final class LoginList {
    let choices: LoginChoices
    private let onPick: (LoginChoices.Row) -> Void
    private(set) var card: NSPopover?
    private var keys: Any?
    private var shown = Date.distantPast
    /// A click this soon was meant for what the list came over: a page could bait a double-click there.
    static let tooSoon: TimeInterval = 0.4

    init(
        _ rows: [LoginChoices.Row], in frame: LoginChoices.Frame? = nil,
        onPick: @escaping (LoginChoices.Row) -> Void
    ) {
        choices = LoginChoices(rows, in: frame)
        self.onPick = onPick
    }
    isolated deinit { close() }

    var isShown: Bool { card?.isShown == true }

    /// `field` is in the coordinates of `web`. The list is as wide as the field, within reason.
    func show(under field: NSRect, of web: NSView) {
        let width = min(max(field.width, Metrics.popoverWidth), Metrics.codeCardWidth)
        let card = Popover.make(
            Popover.host(
                LoginListView(choices: choices) { [weak self] in self?.click($0) }.frame(width: width)),
            behavior: .semitransient)
        self.card = card
        shown = .now
        // A card's text starts where its anchor does; this one's edge does.
        card.show(relativeTo: field.offsetBy(dx: Metrics.popoverInset, dy: 0), of: web, preferredEdge: .maxY)
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak web] event in
            guard let self, isShown, event.window === web?.window else { return event }
            return take(event.keyCode, event.modifierFlags) ? nil : event
        }
    }

    func close() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        card?.close()
        card = nil
    }

    func click(_ row: LoginChoices.Row, at time: Date = .now) {
        if time.timeIntervalSince(shown) >= Self.tooSoon { onPick(row) }
    }

    /// Whether the key was the list's.
    func take(_ key: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        guard flags.isDisjoint(with: [.command, .control, .option, .shift]) else {
            close()
            return false
        }
        switch key {
        case 125: choices.move(by: 1)
        case 126: choices.move(by: -1)
        case 36, 76: onPick(choices.rows[choices.chosen])
        case 53: close()
        default:
            close()
            return false
        }
        return true
    }
}

struct LoginListView: View {
    let choices: LoginChoices
    let onClick: (LoginChoices.Row) -> Void

    var body: some View {
        VStack(spacing: Metrics.lineGap) {
            if let frame = choices.frame { whose(frame) }
            ForEach(Array(choices.rows.enumerated()), id: \.element) { index, row in
                if row == .all { rule }
                Button {
                    onClick(row)
                } label: {
                    line(row, on: index == choices.chosen)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == choices.chosen ? .isSelected : [])
                .onHover { if $0 { choices.chosen = index } }
            }
        }
        .padding(Metrics.rowPlateInset)
    }

    private var rule: some View {
        Divider().padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gapTight)
    }

    /// Whose passwords these are, as the address bar names the page around the frame.
    @ViewBuilder private func whose(_ frame: LoginChoices.Frame) -> some View {
        HStack(spacing: Metrics.gapWide) {
            Image(systemName: "lock").foregroundStyle(.secondary).frame(width: Metrics.control)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: frame.site).font(.ui(TextSize.row, weight: .medium))
                Text("A sign-in inside \(frame.page)").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            .lineLimit(1).truncationMode(.head)   // the end of a site's name says whose it is
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metrics.gapWide)
        .frame(minHeight: TextSize.of(Metrics.rowTwoLine))
        .accessibilityElement(children: .combine)
        rule
    }

    private func line(_ row: LoginChoices.Row, on: Bool) -> some View {
        HStack(spacing: Metrics.gapWide) {
            icon(row, on: on).frame(width: Metrics.control).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: title(row)).font(.ui(TextSize.row, weight: row == .all ? .regular : .medium))
                if let detail = detail(row) {
                    Text(verbatim: detail).font(.ui(TextSize.caption))
                        .foregroundStyle(on ? AnyShapeStyle(Self.onAccent) : AnyShapeStyle(.secondary))
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(on ? Self.onAccent : .primary)
        .padding(.horizontal, Metrics.gapWide)
        .frame(minHeight: TextSize.of(row == .all ? Metrics.rowSection : Metrics.rowTwoLine))
        .background(
            on ? Color(nsColor: .themeAccent) : .clear,
            in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
        )
        .contentShape(Rectangle())
    }
    private static let onAccent = Color(nsColor: .alternateSelectedControlTextColor)

    @ViewBuilder private func icon(_ row: LoginChoices.Row, on: Bool) -> some View {
        if case .account(let entry) = row {
            Image(nsImage: IconTile.site(entry.login.host, size: Metrics.control))
        } else {
            Image(systemName: "key").foregroundStyle(on ? AnyShapeStyle(Self.onAccent) : AnyShapeStyle(.secondary))
        }
    }

    private func title(_ row: LoginChoices.Row) -> String {
        switch row {
        case .account(let entry): entry.login.username
        case .strong: String(localized: "Use a Strong Password")
        case .all: String(localized: "All Passwords…")
        }
    }

    private func detail(_ row: LoginChoices.Row) -> String? {
        switch row {
        case .account(let entry): entry.tags.isEmpty ? nil : entry.tags.map(PasswordTag.title).joined(separator: ", ")
        case .strong(let site): String(localized: "\(BrowserPasswords.strongLength) characters, saved for \(site)")
        case .all: nil
        }
    }
}
