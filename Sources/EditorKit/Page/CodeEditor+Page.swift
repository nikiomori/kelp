import AppKit
import Markdown

/// What the app does on a page: styles from its buttons and menu, links, headings.
extension CodeEditor {
    /// Puts a style on the selection, or takes it off; with nothing selected, on what's typed next.
    public func toggle(_ style: PageMap.Style) {
        let tv = textView
        if !tv.make(tv.writer.toggle(style, tv.selectedRange(), typing: tv.page.typing)) { NSSound.beep() }
        focus()
    }

    /// Makes the selection a link and asks for its address on the page, or shows the address of the link the caret is
    /// in.
    public func editLink() { textView.linkOnPage() }

    /// How the page's words look, for what the app draws among them.
    public struct PageText: Sendable {
        public let size: Double, line: Double, color: NSColor, background: NSColor
        public init(size: Double, line: Double, color: NSColor, background: NSColor) {
            (self.size, self.line, self.color, self.background) = (size, line, color, background)
        }
    }
    public var pageText: PageText {
        let look = textView.page.look
        var color = look.text
        // The label colour is see-through: over the page it's this.
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            if let own = look.text.usingColorSpace(.sRGB), let page = look.background.usingColorSpace(.sRGB) {
                color = page.blended(withFraction: own.alphaComponent, of: own.withAlphaComponent(1)) ?? own
            }
        }
        return PageText(size: look.sizes.text, line: look.sizes.line, color: color, background: look.background)
    }

    /// The colour of a page's links, for what the app draws on it.
    public static var pageLink: NSColor {
        var color = NSColor.linkColor
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor.linkColor.usingColorSpace(.sRGB) ?? color
        }
        return color
    }

    /// The link definitions in the text.
    public var definitions: String { textView.page.map.definitions(in: text) }

    /// Moves the caret to the heading a link's `#name` leads to; false when there's none.
    public func goTo(heading name: String) -> Bool {
        guard let at = textView.page.map.heading(named: name, in: text) else { return false }
        textView.setSelectedRange(NSRange(location: at, length: 0))
        if isField {
            textView.scrollRangeToVisible(textView.selectedRange())
            return true
        }
        let top = max(0, textView.lineRect(at: at).minY - textView.page.look.sizes.line)
        scroll.contentView.scroll(
            to: NSPoint(x: 0, y: min(top, max(0, textView.frame.height - scroll.contentSize.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
        return true
    }
}
