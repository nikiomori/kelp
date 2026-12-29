import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// "What needs doing?": what is typed becomes a goal in a project, which Agents Overview's agent plans. A question can
/// be just asked instead.
struct NewGoal: View {
    let app: AppModel, place: OverviewPlace, field: OverviewField

    var body: some View {
        VStack(spacing: Metrics.gapWide) {
            Host(field: field).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Metrics.inset).frame(minHeight: TextSize.of(Metrics.rowMenu))
                .groupCard().fieldBox()
            if !place.words.allSatisfy(\.isWhitespace) { typed }
        }
    }

    private var typed: some View {
        HStack(spacing: Metrics.gapWide) {
            let projects = Self.projects(app)
            Picker(
                String(localized: "Project"),
                selection: Binding {
                    place.project(among: projects, last: Self.last(app))
                } set: {
                    place.project = $0
                }
            ) {
                ForEach(projects) { Text(verbatim: app.projectName($0.id) ?? $0.name).tag(String?.some($0.id)) }
            }
            .labelsHidden()
            Spacer(minLength: 0)
            if Self.asks(place.words) { OtherButton(String(localized: "Just Ask")) { field.onAsk?(field.text) } }
            Button {
                field.submit()
            } label: {
                HStack(spacing: Metrics.gap) {
                    Text("Start")
                    Image(systemName: "return").font(.symbol(Metrics.iconTiny)).opacity(Metrics.tabDim)
                        .accessibilityHidden(true)
                }
            }
            .controlSize(.large).fixedSize().disabled(projects.isEmpty)
        }
    }

    /// Whether the words are a question, which may want only an answer.
    static func asks(_ words: String) -> Bool {
        words.trimmingCharacters(in: .whitespacesAndNewlines).last.map { "?？".contains($0) } ?? false
    }

    static func projects(_ app: AppModel) -> [Repo] { app.repos.sorted { $0.name.lowercased() < $1.name.lowercased() } }
    /// The project the user was in last.
    static func last(_ app: AppModel) -> String? { app.worktree(app.workbench.workspaceId)?.repoId }

    private struct Host: NSViewRepresentable {
        let field: OverviewField
        func makeNSView(context: Context) -> OverviewField { field }
        func updateNSView(_ view: OverviewField, context: Context) {}
    }
}

extension OverviewPlace {
    /// The project the words are for: the one picked, one they name, or the one the user was in last.
    func project(among projects: [Repo], last: String?) -> String? {
        if let project, projects.contains(where: { $0.id == project }) { return project }
        let said = words.lowercased().split { !$0.isLetter && !$0.isNumber && !"-_.".contains($0) }.map(String.init)
        // The longest name wins, so "tide-api" is not taken for "tide".
        let named = projects.filter { said.contains($0.name.lowercased()) }.max { $0.name.count < $1.name.count }
        return named?.id ?? projects.first { $0.id == last }?.id ?? projects.first?.id
    }
}

/// Where what needs doing is typed. ↩ starts it.
@MainActor
final class OverviewField: NSView, NSTextFieldDelegate {
    private let input = NSTextField()
    private var wantsFocus = false
    /// Where it was typed in when it was taken out of its place. In a narrow page another question on the stage draws
    /// the lists anew, this field with them, and the typing goes on.
    private var typed: NSRange?
    var onType: ((String) -> Void)?, onStart: ((String) -> Void)?, onAsk: ((String) -> Void)?
    var text: String {
        get { input.stringValue }
        set {
            input.stringValue = newValue
            onType?(newValue)
        }
    }
    /// True while what was typed is being handed over.
    var sending = false { didSet { input.isEditable = !sending } }

    init() {
        super.init(frame: .zero)
        let font = NSFont.ui(TextSize.body), hint = String(localized: "What needs doing?")
        input.font = font
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.placeholderAttributedString = NSAttributedString(
            string: hint, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        input.setAccessibilityLabel(hint)
        input.cell?.isScrollable = true
        input.cell?.wraps = false
        input.delegate = self
        // The words have the room there is. Without this a field that can't be edited, as while it sends, is as wide as
        // its text.
        input.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pin(input)
        setContentHuggingPriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Types here, at once or as soon as the page shows the field.
    func focus() {
        wantsFocus = window == nil
        window?.makeFirstResponder(input)
    }
    override func viewWillMove(toSuperview place: NSView?) {
        super.viewWillMove(toSuperview: place)
        if let editor = input.currentEditor() { typed = editor.selectedRange }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        defer { typed = nil }
        if wantsFocus { return focus() }
        // Unless the user types elsewhere by now.
        guard let typed, (window.firstResponder as? NSTextView)?.isEditable != true else { return }
        focus()
        input.currentEditor()?.selectedRange = typed
    }

    /// Whether it has the keyboard, in the window's field editor.
    var isTyping: Bool { input.currentEditor() != nil }

    func submit() { if !text.allSatisfy(\.isWhitespace) { onStart?(text) } }

    /// A click anywhere on the line types in it.
    override func mouseDown(with event: NSEvent) { focus() }

    func controlTextDidChange(_ notification: Notification) { onType?(text) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
        submit()
        return true
    }
}
