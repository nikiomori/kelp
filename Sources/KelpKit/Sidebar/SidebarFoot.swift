import AppKit
import DesignKit

/// The sidebar's foot: one line under a hairline, the shown profile at its start and the built-ins' foot blocks (each
/// plan's use) at its end, on the rows' columns. With nothing to show it takes no room.
@MainActor
final class SidebarFoot: NSView {
    let line = NSStackView()
    let rule = NSBox()
    private lazy var height = heightAnchor.constraint(equalToConstant: Metrics.rowCard)

    init(profile: NSView, ends: [NSView]) {
        super.init(frame: .zero)
        rule.boxType = .separator
        line.orientation = .horizontal
        line.spacing = Metrics.gapWide
        line.detachesHiddenViews = true
        line.setViews([profile], in: .leading)
        line.setViews(ends, in: .trailing)
        profile.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for part in [rule, line] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        // The badge stands on the rows' icon column, the last word ends where their last mark does.
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarOutline.lead + SidebarCell.lead),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarOutline.trail),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            height
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Whether the line has anything to show: a profile, a plan's use.
    var empty: Bool { line.views.allSatisfy { $0.isHidden || $0.fittingSize.width < 1 } }

    /// Takes no room while it has nothing to show (one profile and no plan used yet), and its line's room once it has.
    override func layout() {
        super.layout()
        let room = empty ? 0 : Metrics.rowCard
        rule.isHidden = room == 0
        if height.constant != room { height.constant = room }
    }
}
