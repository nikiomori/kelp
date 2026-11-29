import AppKit
import Core
import DesignKit
import KelpKit

extension CIRuns.Run {
    /// How long the run took, in the words its state needs: "6m 42s", "3m 12s of ~15m", "queued 1m 20s". `usual` is
    /// what this workflow takes, which says "about", not a countdown, because green runs of one project differ by a
    /// factor of four. Nil when the forge didn't say.
    func timeWords(usual: Double?) -> String? {
        guard let elapsed = seconds() else { return nil }
        let span = ciSpan(elapsed)
        switch (status, conclusion) {
        case ("completed", "cancelled"?): return String(localized: "cancelled \(span)")
        case ("completed", _): return span
        case ("in_progress", _): return usual.map { String(localized: "\(span) of ~\(shortSpan($0))") } ?? span
        case ("waiting", _): return String(localized: "waiting \(span)")
        default: return String(localized: "queued \(span)")
        }
    }
}

/// "6m 42s", "1h 31m": a span in two parts at most, the way Kelp says a span.
func ciSpan(_ seconds: Double) -> String { shortSpan(seconds, units: 2, smallest: .second) }

/// Counts up on screen what's still going, without asking the forge, because seconds pass by themselves from when the
/// run began. It runs only while the panel shows, for labels still in a window.
@MainActor
final class CIClock {
    private struct Hand {
        weak var label: NSTextField?
        let text: @MainActor () -> String?
    }
    private var hands: [Hand] = [], timer: Timer?

    func follow(_ label: NSTextField, _ text: @escaping @MainActor () -> String?) {
        hands.append(Hand(label: label, text: text))
        start()
    }

    func start() {
        guard timer == nil, !hands.isEmpty else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }   // a timer on the main run loop calls back on the main thread
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func clear() { hands = [] }

    private func tick() {
        hands.removeAll { $0.label?.window == nil }
        for hand in hands { if let text = hand.text() { hand.label?.stringValue = text } }
        if hands.isEmpty { stop() }
    }
}

/// A run's second line. What the run is sits on the left and gives way first. How long it took and when stand in their
/// own columns on the right, the length a shade brighter, so a list of runs reads down its edge.
@MainActor
final class CIRunMeta: NSView {
    /// "When" keeps its width, so the lengths beside it stand in a column. Under `narrow`, the attempt shrinks to
    /// "↻ 2".
    private static let whenColumn: CGFloat = 26, narrow: CGFloat = 216
    private let attempt: AttemptChip?
    private let who: NSTextField, line: NSStackView
    /// The words with the commit, and without it. A narrow panel keeps the run's number whole, and the tooltip has the
    /// commit.
    private let whole: NSAttributedString, short: NSAttributedString
    private var showsCommit = true
    private lazy var wholeWidth = NSTextField(labelWithAttributedString: whole).fittingSize.width

    /// `extras` is what tells this run from its neighbours, after the number and commit (its workflow, its event).
    init(_ run: CIRuns.Run, extras: [String], usual: Double?, clock: CIClock) {
        attempt = run.attempt.flatMap { $0 > 1 ? AttemptChip($0) : nil }
        whole = Self.who(run, extras, commit: true)
        short = Self.who(run, extras, commit: run.number == nil)
        who = NSTextField(labelWithAttributedString: whole)
        line = NSStackView()
        super.init(frame: .zero)
        who.maximumNumberOfLines = 1
        who.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        who.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let time = NSTextField(labelWithString: run.timeWords(usual: usual) ?? "")
        if !run.finished { clock.follow(time) { run.timeWords(usual: usual) } }
        time.font = .uiDigits(TextSize.caption)
        time.textColor = .labelColor
        // A run still going has no "when" yet, because its time is now.
        let ago = NSTextField(labelWithString: run.finished ? CIRunLook.ago(run.began) : "")
        ago.font = .uiDigits(TextSize.caption)
        ago.textColor = .secondaryLabelColor
        ago.alignment = .right
        ago.widthAnchor.constraint(greaterThanOrEqualToConstant: TextSize.of(Self.whenColumn)).isActive = true
        line.setViews([who] + (attempt.map { [$0] } ?? []) + [NSView(), time, ago], in: .leading)
        line.spacing = Metrics.gapWide
        line.setCustomSpacing(Metrics.gap, after: who)
        for label in [time, ago] as [NSView] {
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        pin(line)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        attempt?.compact = bounds.width < TextSize.of(Self.narrow)   // so the time stays whole
        let need = line.fittingSize.width - who.fittingSize.width + wholeWidth
        let fits = need <= bounds.width
        if fits != showsCommit {
            showsCommit = fits
            who.attributedStringValue = fits ? whole : short
        }
    }

    /// "#67 2f2111f", with the commit in the code font.
    private static func who(_ run: CIRuns.Run, _ extras: [String], commit: Bool) -> NSAttributedString {
        let one = NSMutableParagraphStyle()
        one.lineBreakMode = .byTruncatingTail
        let look: [NSAttributedString.Key: Any] = [
            .font: NSFont.uiDigits(TextSize.caption), .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: one
        ]
        let text = NSMutableAttributedString()
        if let number = run.number { text.append(NSAttributedString(string: "#\(number)", attributes: look)) }
        if commit, let sha = run.shortSHA {
            text.append(NSAttributedString(string: text.length > 0 ? " " : "", attributes: look))
            text.append(
                NSAttributedString(
                    string: sha, attributes: look.merging([.font: NSFont.uiMono(TextSize.caption)]) { $1 }))
        }
        if !extras.isEmpty {
            text.append(
                NSAttributedString(
                    string: (text.length > 0 ? " · " : "") + extras.joined(separator: " · "), attributes: look))
        }
        return text
    }
}

/// The panel's one-line rows.
@MainActor
enum CIRow {
    /// "8 steps passed  2m 04s", with a chevron that opens the steps.
    static func fold(_ fold: CIRuns.StepRow) -> NSView {
        let count = fold.steps.count
        let (mark, text, right): (NSView, String, String?) =
            switch fold {
            case .passed:
                (
                    CIRunLook.mark("completed", "success"), String(localized: "\(count) steps passed"),
                    ciSpan(fold.steps.compactMap { $0.seconds() }.reduce(0, +))
                )
            case .skipped: (CIRunLook.mark("completed", "skipped"), String(localized: "\(count) steps skipped"), nil)
            case .upcoming, .one: (CIRunLook.mark("queued", nil), String(localized: "\(count) steps to go"), nil)
            }
        return line(mark, text, font: .ui(TextSize.caption), color: .secondaryLabelColor, right: right).cell
    }

    /// A mark, a name, and a number on the right; the number's label is returned for what counts up.
    static func line(_ mark: NSView, _ name: String, font: NSFont, color: NSColor, right: String?) -> (
        cell: NSView, time: NSTextField?
    ) {
        let label = NSTextField(labelWithString: name)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        guard let right else { return (row([mark, label]), nil) }
        let time = NSTextField(labelWithString: right)
        time.font = .uiDigits(TextSize.caption)
        time.textColor = .secondaryLabelColor
        return (row([mark, label, NSView(), time]), time)
    }

    static func row(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.spacing = 6
        stack.alignment = .centerY
        let cell = NSTableCellView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -Metrics.inset),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}

/// "attempt 2", shown only from the second try on.
@MainActor
private final class AttemptChip: PointerControl {
    private let label = NSTextField(labelWithString: "")
    private let attempt: Int
    var compact = false { didSet { if compact != oldValue { show() } } }

    init(_ attempt: Int) {
        self.attempt = attempt
        super.init(frame: .zero)
        restFill = .fillRest
        layer?.cornerRadius = Metrics.radiusXS
        isEnabled = false
        toolTip = String(localized: "Attempt \(attempt) of this run")
        label.font = .ui(TextSize.micro, weight: .medium)   // a chip's words
        label.textColor = .secondaryLabelColor
        pin(label, inset: NSEdgeInsets(top: 0, left: Metrics.gapTight, bottom: 0, right: Metrics.gapTight))
        setContentCompressionResistancePriority(.required, for: .horizontal)
        show()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Narrow, the word gives way to Re-run's symbol, drawn rather than typed as "↺".
    private func show() {
        if compact {
            label.attributedStringValue = .signed(
                "arrow.counterclockwise", attempt, size: TextSize.micro, color: .secondaryLabelColor)
        } else {
            label.stringValue = String(localized: "attempt \(attempt)")
        }
    }
}
