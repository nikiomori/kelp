import AppKit
import SwiftUI

/// Settings › Appearance › Text size: larger text in the app's own chrome (sidebar, inspector, tabs, bars, popovers)
/// for people who want it. Code (the terminal, the editor, a diff) has its own font size. It is set as settings
/// change, before the views that follow the setting hear of it: the sidebar redraws, the inspector's panels are
/// rebuilt, and the tabs retitle.
/// Limit: other views built before the change (a tab's toolbar and status bar) keep their size until they are built
/// again; following the setting there too means each tracking it.
@MainActor
public enum TextSize {
    public internal(set) static var scale: CGFloat = 1
    /// The theme's face for the chrome: one of the system font's own designs, so weights and sizes keep working.
    public internal(set) static var design = NSFontDescriptor.SystemDesign.default

    /// The chrome's sizes, named as the design system names them, so code writes `.ui(TextSize.row)`, not a number.
    /// The question over the one field of an otherwise empty page: 28.
    public nonisolated static let hero: CGFloat = 28
    /// This one is the one big line of a page (a project's name on its empty workspace, a tab's own title, a meter's
    /// number): 20.
    public nonisolated static let title: CGFloat = 20
    /// A conversation that has the page to itself, which is read from further away than a chat beside code: 16.
    public nonisolated static let talk: CGFloat = 16
    /// A card's name, a popover's headline, the field you type what you want into (Quick Open, the start prompt): 15.
    public nonisolated static let heading: CGFloat = 15
    /// Text to read at length, a chat's: 14.
    public nonisolated static let reading: CGFloat = 14
    /// Text in a panel, a sheet, a popover: 13.
    public nonisolated static let body: CGFloat = 13
    /// A list row's title, a field: 12.
    public nonisolated static let row: CGFloat = 12
    /// Secondary text, a section title, a row's second line, a count: 11.
    public nonisolated static let caption: CGFloat = 11
    /// A badge's letters, the smallest text: 10.
    public nonisolated static let micro: CGFloat = 10

    public static func apply(_ name: String?) { scale = ["large": 1.15, "larger": 1.3][name ?? ""] ?? 1 }
    public static func apply(design name: String?) {
        design = ["mono": .monospaced, "serif": .serif, "rounded": .rounded][name ?? ""] ?? .default
    }

    /// A row or a spacing measured for normal text, scaled to this text size.
    public static func of(_ points: CGFloat) -> CGFloat { (points * scale).rounded() }
    /// The height of a capsule in the window bar (the search, an update, what runs) at this text size: a control's
    /// (`Metrics.control`), scaled, but never so tall that less than 2 pt of the title bar is left above it and below
    /// it.
    public static var barCapsule: CGFloat { min(of(Metrics.control), Metrics.titleBar - 4) }
}

extension NSFont.Weight {
    /// A name with something new (an agent that finished, not looked at yet), among names in the regular weight. A step
    /// up and no more: bold beside them looked like another font.
    public static let news = medium
}

@MainActor
extension NSFont {
    /// The system font at `size` for normal text, scaled by the text-size setting.
    public static func ui(_ size: CGFloat, weight: Weight = .regular) -> NSFont {
        let font = NSFont.systemFont(ofSize: TextSize.of(size), weight: weight)
        guard TextSize.design != .default, let descriptor = font.fontDescriptor.withDesign(TextSize.design) else {
            return font
        }
        return NSFont(descriptor: descriptor, size: 0) ?? font
    }
    /// Digits of one width, so a count or a time that changes doesn't push what's beside it: in a look's own typeface
    /// too.
    public static func uiDigits(_ size: CGFloat, weight: Weight = .regular) -> NSFont {
        guard TextSize.design != .default else {
            return .monospacedDigitSystemFont(ofSize: TextSize.of(size), weight: weight)
        }
        let font = NSFont.ui(size, weight: weight)
        let tabular = font.fontDescriptor.addingAttributes([
            .featureSettings: [
                [
                    NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                    NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector
                ]
            ]
        ])
        return NSFont(descriptor: tabular, size: 0) ?? font
    }
    /// Monospaced, for short machine text in the chrome (a command to run, a hash): `code-xs`.
    public static func uiMono(_ size: CGFloat, weight: Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: TextSize.of(size), weight: weight)
    }
}

@MainActor
extension NSTextField {
    /// One line of chrome text, cut at `truncation`. It's the first view to give way when its line is too narrow.
    public static func label(
        _ text: String, font: NSFont, color: NSColor = .labelColor, truncation: NSLineBreakMode = .byTruncatingTail
    ) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.lineBreakMode = truncation
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    /// A section's title over its rows, as SwiftUI's `sectionTitle()`: 11 semibold, secondary.
    public static func sectionTitle(_ text: String) -> NSTextField {
        label(text, font: .ui(TextSize.caption, weight: .semibold), color: .secondaryLabelColor)
    }
}

/// The same fonts for SwiftUI views, so they follow Text size and the look's font too.
@MainActor
extension Font {
    public static func ui(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(NSFont.ui(size, weight: weight) as CTFont)
    }
    public static func uiMono(_ size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(NSFont.uiMono(size, weight: weight) as CTFont)
    }
    /// The font for an `Image(systemName:)` in the chrome: the symbols' one weight at a size from Metrics. It doesn't
    /// grow with Text size, as `NSImage.SymbolConfiguration.chrome` doesn't, so a SwiftUI ⋯ or ⓘ matches AppKit's.
    public static func symbol(_ size: CGFloat = Metrics.iconPoint) -> Font {
        Font(NSFont.systemFont(ofSize: size, weight: Metrics.iconWeight) as CTFont)
    }
}

@MainActor
extension View {
    /// A section's title over its rows: 11 semibold, secondary. One look for every titled section.
    public func sectionTitle() -> some View {
        font(.ui(TextSize.caption, weight: .semibold)).foregroundStyle(.secondary)
    }
    /// A section's title in a column of sections: `sectionTitle()` at the bottom of a section row's height, where
    /// `SectionHeading` stands it in AppKit.
    public func sectionHeading() -> some View {
        sectionTitle().frame(height: TextSize.of(Metrics.rowSection), alignment: .bottom)
    }
    /// A line that says there's nothing here or why: 12, secondary.
    public func quietNote() -> some View { font(.ui(TextSize.row)).foregroundStyle(.secondary) }
}

@MainActor
extension NSAttributedString {
    /// A palette row's name with what was typed in bold, each word of it where it first occurs. A line of output is set
    /// monospaced (`mono`), a size smaller as code is in the chrome.
    public static func found(_ title: String, by typed: String, mono: Bool = false) -> NSAttributedString {
        let font = mono ? NSFont.uiMono(TextSize.row) : .ui(TextSize.body)
        let bold = mono ? NSFont.uiMono(TextSize.row, weight: .semibold) : .ui(TextSize.body, weight: .semibold)
        let text = NSMutableAttributedString(string: title, attributes: [.font: font])
        for word in typed.split(separator: " ") {
            let range = (title as NSString).range(of: String(word), options: .caseInsensitive)
            if range.location != NSNotFound { text.addAttribute(.font, value: bold, range: range) }
        }
        return text
    }
}

extension NSParagraphStyle {
    /// One line cut short with "…". Styled text needs it in the string itself, because it ignores the field's own line
    /// break mode. Shared by every thread: nothing changes it after it's made.
    nonisolated(unsafe) public static let truncatingTail: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()
}
