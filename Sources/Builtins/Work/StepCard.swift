import AppKit
import Core
import DesignKit

/// The card a Timeline bar shows under the pointer: the tool, the whole command or path, how long it took and how it
/// ended, and when it started with the tokens of the request that made it.
@MainActor
final class StepCard: NSViewController {
    private let bar: TurnTimeline.Bar

    init(_ bar: TurnTimeline.Bar) {
        self.bar = bar
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        guard let step = bar.step else { return view = NSView() }
        let title = bar.count > 1 ? bar.label : step.tool
        var lines: [NSView] = [NSTextField.label(title, font: .ui(TextSize.heading, weight: .semibold))]
        if !step.detail.isEmpty {
            let detail = NSTextField(wrappingLabelWithString: step.detail)
            detail.font = .uiMono(TextSize.caption)
            detail.preferredMaxLayoutWidth = Metrics.popoverWidth
            lines.append(detail)
        }
        let (ended, color) = Self.ended(bar)
        lines.append(NSTextField.label(ended, font: .ui(TextSize.row), color: color))
        lines.append(
            NSTextField.label(Self.facts(bar), font: .uiDigits(TextSize.caption), color: .secondaryLabelColor))
        let column = NSStackView(views: lines)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = Metrics.gap
        column.edgeInsets = NSEdgeInsets(
            top: Metrics.popoverInset, left: Metrics.popoverInset, bottom: Metrics.popoverInset,
            right: Metrics.popoverInset)
        view = column
    }

    /// How the step ended: "Failed after 1m 10s · exit 1", "Waited 52s for you", "Took 2m 3s".
    nonisolated static func ended(_ bar: TurnTimeline.Bar) -> (String, NSColor) {
        let took = TurnTimeline.span(bar.length)
        switch bar.look {
        case .failed:
            let exit = bar.step?.exit.map { " · " + String(localized: "exit \($0)") } ?? ""
            return (String(localized: "Failed after \(took)") + exit, .textRed)
        case .asks: return (String(localized: "Waited \(took) for you"), .labelColor)
        default: return (String(localized: "Took \(took)"), .labelColor)
        }
    }

    /// "started 3:00 · 12.4K tokens in, 0.6K out": the tokens are left out when the log doesn't give them.
    nonisolated static func facts(_ bar: TurnTimeline.Bar) -> String {
        let started = Duration.seconds(bar.from).formatted(.time(pattern: .minuteSecond))
        var parts = [String(localized: "started \(started)")]
        if let input = bar.step?.tokensIn, let output = bar.step?.tokensOut {
            parts.append(String(localized: "\(count(input)) tokens in, \(count(output)) out"))
        }
        return parts.joined(separator: " · ")
    }

    private nonisolated static func count(_ tokens: Int) -> String {
        tokens.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}
