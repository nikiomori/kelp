import AppKit
import DesignKit
import Markdown

/// What the app makes of a page's boxes (`CodeEditor.steps`): the steps an agent can be started on. Lines are the
/// text's, from 1.
public struct PageSteps {
    public enum State: Sendable {
        /// ▶ stands after its words while the pointer is on it.
        case open
        /// Done, or an agent is on it.
        case plain
        /// An agent's own idea: it's faint, and a click on its box takes it.
        case proposed
    }
    /// The state of the step written as this line.
    var state: (String) -> State
    var tip: () -> String
    var run: (Int) -> Void, take: (Int) -> Void
    public init(
        state: @escaping (String) -> State, tip: @escaping () -> String, run: @escaping (Int) -> Void,
        take: @escaping (Int) -> Void
    ) {
        (self.state, self.tip, self.run, self.take) = (state, tip, run, take)
    }
}

extension CodeEditor {
    public var steps: PageSteps? {
        get { pageUse.steps }
        set {
            pageUse.steps = newValue
            textView.page.styled = nil
            textView.stylePage()
        }
    }
}

extension EditorTextView {
    /// What a row's box is to the app; nil for a row that has none, or on a page with no steps.
    func step(_ row: PageMap.Row) -> PageSteps.State? {
        guard case .box = row.marker, let steps = editor?.steps else { return nil }
        let line = (string as NSString).substring(
            with: (string as NSString).lineRange(for: NSRange(location: row.text.location, length: 0)))
        return steps.state(line.trimmingCharacters(in: .newlines))
    }

    /// The text's line a row is on, from 1.
    func line(of row: PageMap.Row) -> Int {
        (string as NSString).substring(to: row.text.location).utf16.count { $0 == 10 } + 1
    }

    /// A click on the box of a step an agent proposed. False: the box is ticked.
    func takeStep(_ row: PageMap.Row) -> Bool {
        guard step(row) == .proposed else { return false }
        editor?.steps?.take(line(of: row))
        return true
    }
}

/// ▶ after the words of the step under the pointer: it starts an agent on that step.
@MainActor
final class PageRun {
    let button: IconButton
    private weak var text: EditorTextView?
    private var row: PageMap.Row?

    init(_ text: EditorTextView) {
        self.text = text
        button = IconButton(.symbol("play.fill", size: Metrics.iconTiny), tip: "") {}
        button.onClick = { [weak self] in self?.start() }
        button.isHidden = true
        button.translatesAutoresizingMaskIntoConstraints = true
        button.frame.size = button.fittingSize
        text.addSubview(button)
    }

    /// Stands after the step at `point`, or goes when there's none to start.
    func point(at point: NSPoint) {
        guard let text, text.isEditable, let at = text.row(at: point) else { return hide() }
        let found = text.page.map.rows[at]
        guard found.text.length > 0, text.step(found) == .open else { return hide() }
        let last = text.lineRect(at: NSMaxRange(found.text) - 1), side = button.frame.height
        button.setFrameOrigin(NSPoint(x: last.maxX + Metrics.gapTight, y: (last.midY - side / 2).rounded()))
        row = found
        guard button.isHidden else { return }
        button.toolTip = text.editor?.steps?.tip()
        button.fadeIn()
    }

    func hide() {
        row = nil
        if !button.isHidden { button.isHidden = true }
    }

    private func start() {
        guard let text, let row else { return }
        hide()
        text.editor?.steps?.run(text.line(of: row))
    }
}

extension EditorTextView {
    /// The step's ▶ under the pointer, as a list for the views the pointer can be on.
    func pointRun(at point: NSPoint) -> [NSView] {
        guard let editor, editor.steps != nil else { return [] }
        let run = editor.pageUse.run ?? PageRun(self)
        editor.pageUse.run = run
        run.point(at: point)
        return [run.button]
    }
}
