import AppKit
import Core
import DesignKit
import KelpKit

/// A branch's CI in one mark. It shows a check's mark (`CheckMark`) while CI runs and once it passed, the agents'
/// orange ◎ while a deploy waits for someone's approval, and a red dot (`Dot`) when it failed: CheckMark's filled ✕ was
/// the loudest thing in the sidebar and read as a window's close button. When `spelled`, the mark says "CI" instead.
/// The mark sits over the image slot of a chip or a badge, and lets clicks through to it. The shell shows it through
/// `FolderCI.mark`.
@MainActor
final class CIMark: NSView {
    private let check = CheckMark(.passed), waiting = StatusMark(.row), dot = Dot(.systemRed)
    private let word = NSTextField(labelWithString: "CI")
    var state: CIRuns.State? { didSet { if state != oldValue { update() } } }
    /// Set under the pointer (on a sidebar row's CI badge), where a failure says "CI" in place of its dot, as the
    /// changes dot shows its counts.
    var spelled = false { didSet { if spelled != oldValue { update() } } }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        word.font = .ui(TextSize.caption, weight: .semibold)
        word.textColor = .textRed
        for part in [check, waiting, dot, word] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
            NSLayoutConstraint.activate([
                part.centerXAnchor.constraint(equalTo: centerXAnchor),
                part.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side), heightAnchor.constraint(equalToConstant: Self.side)
        ])
        update()
    }
    required init?(coder: NSCoder) { fatalError() }
    /// A row's mark square, growing with Text size, as `CheckMark` does.
    private static var side: CGFloat { TextSize.of(Metrics.mark) }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    /// The marks say nothing to accessibility, because the chip or badge the mark sits on says what CI does.
    override func accessibilityChildren() -> [Any]? { [] }

    /// How much wider than its square the mark is while it says "CI", which is the room a row must keep for it.
    var overhang: CGFloat {
        spelled && state == .failed ? max(0, ceil(word.intrinsicContentSize.width) - Self.side) : 0
    }

    private func update() {
        isHidden = state == nil
        check.isHidden = state != .passed && state != .running
        check.state = state == .running ? .running : .passed
        // The ring hides itself without a status, and shows itself again whenever it comes into a window or the
        // appearance changes, so it is told a status, never hidden from here.
        waiting.status = state == .waiting ? .waiting : nil
        dot.isHidden = state != .failed || spelled
        word.isHidden = state != .failed || !spelled
    }

    /// Makes a mark for the shell (`FolderCI.mark`): the view, and a function that shows a state in it and returns its
    /// `overhang`.
    static func made() -> (view: NSView, show: @MainActor (CIRuns.State?, Bool) -> CGFloat) {
        let mark = CIMark()
        return (
            mark,
            { state, spelled in
                mark.state = state
                mark.spelled = spelled
                return mark.overhang
            }
        )
    }
}
