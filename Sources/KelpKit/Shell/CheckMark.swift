import AppKit
import Core
import DesignKit
import SwiftUI

/// A check's result (a CI run, a pull request's checks) in one mark: a filled ✓ in grey when it passed, a filled ✕ in
/// the system red when it failed, and the agents' spinning ring while it runs (`StatusMark`), still under Reduce
/// Motion. It is a row's mark (`Metrics.mark`) and grows with Text size. VoiceOver hears the state in words.
@MainActor
package final class CheckMark: NSView {
    package enum State: Sendable, CaseIterable { case passed, failed, running }
    package var state: State { didSet { if state != oldValue { update() } } }
    private let image = NSImageView(), ring = StatusMark(.row)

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
        let side = TextSize.of(Metrics.mark)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side), heightAnchor.constraint(equalToConstant: side)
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
        image.symbolConfiguration = .chrome(TextSize.of(Metrics.mark) - 1)
        image.contentTintColor = state == .passed ? .secondaryLabelColor : .systemRed
    }
}

/// `CheckMark` in SwiftUI (a pull request's checks in a card or on a board), so a check has one look, its spinning
/// ring included.
package struct CheckIcon: NSViewRepresentable {
    let state: CheckMark.State
    package init(_ state: CheckMark.State) { self.state = state }
    package func makeNSView(context: Context) -> CheckMark { CheckMark(state) }
    package func updateNSView(_ mark: CheckMark, context: Context) { mark.state = state }
}

extension CheckMark.State {
    /// A pull request's checks in one mark (`CIRuns.state`): failed if any did, running while any runs, else passed.
    package init?(_ checks: GitHub.PullRequest.Checks) {
        switch CIRuns.state(checks) {
        case .failed: self = .failed
        case .running: self = .running
        case .passed: self = .passed
        case .waiting, nil: return nil
        }
    }
}

/// A pull request's state as every list shows it, beside its colour (`NSColor.pullRequest`).
extension GitHub.PullRequest {
    /// A merged and a closed pull request each have a shape of their own, so neither is told from an open one by its
    /// colour alone. A draft keeps the open one's, because its words say "draft".
    package var symbol: String {
        switch isDraft ? "DRAFT" : state {
        case "MERGED": "arrow.triangle.merge"
        case "CLOSED": "xmark.circle"
        default: "arrow.triangle.pull"
        }
    }
    /// "Draft", "Merged", "Closed" or "Open".
    package var stateWord: String {
        switch isDraft ? "DRAFT" : state {
        case "DRAFT": String(localized: "Draft")
        case "MERGED": String(localized: "Merged")
        case "CLOSED": String(localized: "Closed")
        default: String(localized: "Open (state)", defaultValue: "Open")
        }
    }
}
