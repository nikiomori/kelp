import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import SwiftUI

/// The preview over the rows of Settings › Editor: the real editor, read-only, on a few lines of Swift. It shows the
/// font, colors, wrapping, rulers, whitespace, brackets and guides as those rows set them for every language, through
/// `FileRules.applyLooks`, as a file's tab does.
struct EditorSample: NSViewRepresentable {
    @Environment(AppModel.self) private var app

    /// The editor sample as a settings section's preview, framed like the terminal's preview.
    static func card() -> AnyView {
        AnyView(
            EditorSample().overlay(
                RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous).strokeBorder(
                    Color.primary.opacity(0.12))))
    }

    private static let sample = """
        struct Agent {
            let name: String
            func greet(_ people: [String]) -> String {
                let line = people.map { "Hello, \\($0)! \\(name) has three agents waiting, and one asks to run npm test" }
                return line.joined(separator: "\\n")  \u{20}
            }
        }
        """

    func makeCoordinator() -> CodeEditor {
        let editor = CodeEditor(text: Self.sample, url: URL(fileURLWithPath: "/sample.swift"), editable: false)
        editor.marksCursor = false   // nobody types here, so there is no line of theirs to mark
        return editor
    }
    /// Clipped to its card's corners by its layer, because SwiftUI's clip shape doesn't reach into an AppKit view: the
    /// last line and the scroller's marks drew past the card.
    func makeNSView(context: Context) -> NSView {
        let view = context.coordinator.view
        view.wantsLayer = true
        view.layer?.cornerRadius = Metrics.radiusMD
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    /// As tall as the sample's lines at the editor's font, with the text's margins, so every line shows whole. The
    /// height is the scroll view's own measure for that much text, so a horizontal scroller that takes room (Show
    /// scroll bars: Always, or a mouse) adds its height instead of covering the last line.
    /// Limit: a line wrapped by "Wrap long lines" takes a row more, and the last row is then cut off.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        guard let scroll = nsView as? NSScrollView else { return nil }
        let margin = (scroll.documentView as? NSTextView)?.textContainerInset.height ?? 0
        let line = NSLayoutManager().defaultLineHeight(for: CodeEditor.font) + CodeEditor.lineExtra
        let lines = Self.sample.split(separator: "\n", omittingEmptySubsequences: false).count
        let text = NSSize(
            width: proposal.replacingUnspecifiedDimensions().width, height: ceil(CGFloat(lines) * line + 2 * margin))
        let frame = NSScrollView.frameSize(
            forContentSize: text, horizontalScrollerClass: scroll.hasHorizontalScroller ? NSScroller.self : nil,
            verticalScrollerClass: nil, borderType: scroll.borderType, controlSize: .regular,
            scrollerStyle: scroll.scrollerStyle)
        return CGSize(width: text.width, height: frame.height)
    }

    func updateNSView(_ view: NSView, context: Context) {
        let editor = context.coordinator
        _ = app.themes.editorRevision   // redraws when ThemeManager sets the editor's font, colors or wrapping
        FileRules.applyLooks(to: editor, app.settings, language: nil)
        // Refreshes a moment later, because ThemeManager applies a settings change only after the views that read it
        // are told.
        DispatchQueue.main.async { editor.refreshAppearance() }
    }
}
