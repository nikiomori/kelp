import AppKit
import DesignKit
import KelpKit

/// While the session's program waits for a password (`Session.passwordPrompt`), typing in the pane's terminal is
/// hidden from other apps (`GhosttyTerminalView.hidesTyping`) and a lock at its top right says so.
extension PaneView {
    func followPassword() {
        let sid = sessionId
        track(owner: self) { [app] in
            app.session(sid)?.passwordPrompt == true
        } changed: { [weak self] asks in
            guard let self else { return }
            ghostty?.hidesTyping = asks
            guard asks || lock != nil else { return }   // made at the first prompt
            let lock = lock ?? LockPill(in: self, under: lines)
            self.lock = lock
            lock.show(asks)
        }
    }
}

/// The lock at the top right of a terminal whose program waits for a password, where the find bar goes. It lets
/// clicks through, as the link pill does.
@MainActor
final class LockPill: NSView {
    let label = NSTextField(labelWithString: String(localized: "Typing is hidden from other apps"))

    init(in host: NSView, under top: NSView) {
        super.init(frame: .zero)
        label.font = .ui(TextSize.row)
        let icon = NSImageView(image: .symbol("lock.fill", nil, size: Metrics.iconSmall))
        icon.contentTintColor = .labelColor
        let row = NSStackView(views: [icon, label])
        row.spacing = Metrics.gap
        let plate = NSView()
        let inset = NSEdgeInsets(
            top: Metrics.gapTight, left: Metrics.gapWide, bottom: Metrics.gapTight, right: Metrics.gapWide)
        plate.pin(row, inset: inset)
        pin(FloatingCard(plate, radius: (label.fittingSize.height + inset.top + inset.bottom) / 2))   // a capsule
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        NSLayoutConstraint.activate([   // as the find bar floats (`FindCard.float`)
            topAnchor.constraint(equalTo: top.bottomAnchor, constant: Metrics.gapWide),
            trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -Metrics.gapWide * 2)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Fades in over `Motion.fast`, and out in two thirds of that.
    func show(_ on: Bool) {
        guard on else { return fadeOut(Motion.fast * 2 / 3, timing: nil) { [weak self] in self?.alphaValue != 0 } }
        fadeIn(Motion.fast)
    }
}
