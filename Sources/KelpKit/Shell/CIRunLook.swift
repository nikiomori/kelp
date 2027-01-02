import AppKit
import Core
import DesignKit

/// How a CI run reads, in CI Runs (Issues) and on the Source Control panel (Git).
@MainActor
package enum CIRunLook {
    /// The mark for a run: `CheckMark` when it passed, failed or runs (a grey filled ✓, a red filled ✕, the agents'
    /// spinning ring), the agents' orange waiting ring while it waits for someone's approval (as the sidebar's CI
    /// mark), an empty circle while it waits its turn, and a grey – when skipped or cancelled. A pass is not green:
    /// colour is kept for what broke or waits for you. Every mark is a row's mark square (`Metrics.mark`, growing with
    /// Text size), so a run's name stands in one place whatever its state.
    package static func mark(_ status: String, _ conclusion: String?) -> NSView {
        let words = Self.words(status, conclusion)
        if status == "reading" {   // a step still being read: Kelp's spinner, as the interface waits
            let spinner = Spinner.mini()
            spinner.startAnimation(nil)
            return sized(spinner)
        }
        if approval(status, conclusion) {
            let ring = StatusMark(.row)
            ring.status = .waiting
            ring.toolTip = words
            return ring
        }
        let check: CheckMark.State? =
            switch (status, conclusion) {
            case ("in_progress", _): .running
            case ("completed", "success"?): .passed
            case ("completed", "skipped"?), ("completed", "cancelled"?), ("completed", "neutral"?): nil
            case ("completed", _): .failed
            default: nil
            }
        if let check {
            let mark = CheckMark(check)
            mark.toolTip = words   // CI's own words ("Succeeded"), which VoiceOver hears too
            mark.setAccessibilityLabel(words)
            return mark
        }
        let view = NSImageView(image: .symbol(status == "completed" ? "minus.circle" : "circle", words))
        view.contentTintColor = .secondaryLabelColor
        view.toolTip = words
        view.symbolConfiguration = .chrome(side - 1)   // drawn as CheckMark draws its circles
        view.imageScaling = .scaleProportionallyDown
        return sized(view)
    }

    private static func sized(_ view: NSView) -> NSView {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: side), view.heightAnchor.constraint(equalToConstant: side)
        ])
        return view
    }
    private static var side: CGFloat { TextSize.of(Metrics.mark) }

    package static func words(_ status: String, _ conclusion: String?) -> String {
        switch (status, conclusion) {
        case ("completed", "success"?): String(localized: "Succeeded")
        case ("completed", "skipped"?): String(localized: "Skipped")
        case ("completed", "cancelled"?): String(localized: "Cancelled")
        case ("completed", "neutral"?): String(localized: "Neutral")
        case _ where approval(status, conclusion): String(localized: "Waiting for approval")
        case ("completed", _): String(localized: "Failed")
        case ("in_progress", _): String(localized: "Running")
        default: String(localized: "Queued")
        }
    }

    /// True when a run waits for someone's approval (a deploy to a protected environment, a fork's first run), which
    /// the sidebar's CI mark counts as waiting (`CIRuns.state`).
    private static func approval(_ status: String, _ conclusion: String?) -> Bool {
        status == "waiting" || conclusion == "action_required"
    }

    /// The tooltip's line for a run's row that a ⌘-click opens on its site: GitLab's pipelines are under "/-/".
    package static func clickTip(_ url: String) -> String {
        String(localized: "⌘-click: open on \(url.contains("/-/pipelines/") ? "GitLab" : "GitHub")")
    }

    package static func ago(_ iso: String) -> String {
        guard let date = CIRuns.date(iso) else { return "" }
        // "4m", "2h": one way to say when, as the graph and the sidebar do (it used to read "1d ago" here)
        return shortAgo(date)
    }
}

/// The CI built-in's mark (`FolderCI.mark`) where the shell shows one: a sidebar row, the branch chip. The mark is made
/// once there is a state to show, so a built-in switched on later still marks a row or chip made before.
@MainActor
@_spi(Window) public final class CIMarkSlot {
    /// Where the mark sits, a row's mark square (`side`). Clicks go through it to the chip or badge it's on.
    package let view: NSView = PassThrough()
    private let app: AppModel
    private var mark: (view: NSView, show: @MainActor (CIRuns.State?, Bool) -> CGFloat)?
    package var state: CIRuns.State? { didSet { if state != oldValue { refresh() } } }
    /// True under the pointer (on a sidebar row's CI badge). A failure then says "CI" where its dot was.
    package var spelled = false { didSet { if spelled != oldValue { refresh() } } }
    /// How much wider than its square the mark is now, which is the room a row must keep for it.
    package private(set) var overhang: CGFloat = 0

    package init(_ app: AppModel) {
        self.app = app
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Self.side),
            view.heightAnchor.constraint(equalToConstant: Self.side)
        ])
    }
    /// The mark's square: a row's mark, growing with Text size, as the marks in it (`CheckMark`) do.
    static var side: CGFloat { TextSize.of(Metrics.mark) }

    private func refresh() {
        if mark == nil, state != nil, let made = app.extensions.all.ci?.mark() {
            mark = made
            view.addSubview(made.view)
            NSLayoutConstraint.activate([
                made.view.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                made.view.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
        }
        overhang = mark?.show(state, spelled) ?? 0
    }

    /// An empty image that holds the mark's place in a button's title or image slot.
    package static func room(_ side: CGFloat = side) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in true }
    }

    private final class PassThrough: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
