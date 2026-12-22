import AppKit
import Core
import DesignKit

/// The sidebar's colours and font. The list sits on a card in the terminal's background, its text is in the terminal's
/// foreground and its steps (`InkShade`), so the column reads as one with the terminals beside it; its letters are the
/// system's at the chrome's row size, as the tabs, the inspector and Settings are. With the theme left to Ghostty, the
/// colours come from Ghostty's config. A state that wants you is in orange or red, the system's text shades of them; an
/// answer given while the agent's work still runs is in blue.
package struct SidebarInk: Equatable {
    package var fg: NSColor, bg: NSColor, font: NSFont
    var bold: NSFont { NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
    package func callAsFunction(_ shade: InkShade) -> NSColor { fg.ink(shade) }
    static let asks = NSColor.textOrange, failed = NSColor.textRed, answered = NSColor.textBlue

    /// The ink of the theme on show now. A view that draws with it follows `of(_:)` with `track`.
    @MainActor package static func of(_ app: AppModel) -> SidebarInk {
        let colors = app.themes.shown?.terminal, ghostty = colors == nil ? GhosttyConfig.load() : nil
        let font = NSFont.ui(TextSize.row)
        let fg = (colors?.foreground ?? ghostty?.foreground).flatMap { NSColor(hex: $0) } ?? .labelColor
        return SidebarInk(fg: fg, bg: app.themes.terminalBackground, font: font)
    }
}
