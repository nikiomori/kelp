import AppKit
import DesignKit

/// A check's result (a CI run, a pull request's checks) in one mark: a filled ✓ in grey when it passed, a filled ✕ in
/// the system red when it failed, and the agents' spinning ring while it runs (`StatusMark`), still under Reduce
/// Motion. VoiceOver hears the state in words.
@MainActor
package final class CheckMark: NSView {
    package enum State: Sendable, CaseIterable { case passed, failed, running }
    package var state: State { didSet { if state != oldValue { update() } } }
    private let image = NSImageView(), ring = StatusMark(size: Metrics.mark)

    package init(_ state: State) {
        self.state = state
        super.init(frame: .zero)
        ring.announces = false   // the mark says "Running", not an agent's "Working"
        for part in [image, ring] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
            NSLayoutConstraint.activate([
                part.centerXAnchor.constraint(equalTo: centerXAnchor),
                part.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Metrics.mark),
            heightAnchor.constraint(equalToConstant: Metrics.mark)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        update()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func update() {
        let running = state == .running
        ring.status = running ? .working : nil
        image.isHidden = running
        let words =
            switch state {
            case .passed: String(localized: "Passed")
            case .failed: String(localized: "Failed")
            case .running: String(localized: "Running")
            }
        toolTip = words
        setAccessibilityLabel(words)
        guard !running else { return }
        // A circle in the mark's square is drawn a size smaller, as `StatusMark` draws its own.
        image.image = .symbol(state == .passed ? "checkmark.circle.fill" : "xmark.circle.fill", words)
        image.symbolConfiguration = .chrome(Metrics.mark - 1)
        image.contentTintColor = state == .passed ? .secondaryLabelColor : .systemRed
    }
}
