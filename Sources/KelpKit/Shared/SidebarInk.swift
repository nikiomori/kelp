import AppKit
import Core
import DesignKit

/// The sidebar's colours and font. The list lies on a `SidebarCard`, its text in the terminal's foreground
/// and its steps (`InkShade`), so the column reads as one with the terminals beside it; its letters are the system's at
/// the chrome's row size, as the tabs, the inspector and Settings are. With the theme left to Ghostty the text is the
/// system's label, which reads on the system's material in any appearance. A state that wants you is in orange or
/// red, the system's text shades of them; an answer given while the agent's work still runs is in blue.
package struct SidebarInk: Equatable {
    @_spi(Window) public var fg: NSColor, bg: NSColor, font: NSFont
    @MainActor @_spi(Window) public var news: NSFont { .ui(TextSize.row, weight: .news) }
    package func callAsFunction(_ shade: InkShade) -> NSColor { fg.ink(shade) }
    @_spi(Window) public static let asks = NSColor.textOrange, failed = NSColor.textRed, answered = NSColor.textBlue

    /// The ink of the theme on show now. A view that draws with it follows `of(_:)` with `track`.
    @MainActor package static func of(_ app: AppModel) -> SidebarInk {
        let own = app.themes.shown?.terminal?.foreground
        return SidebarInk(
            fg: own.flatMap { NSColor(hex: $0) } ?? label(dark: app.themes.paintedDark),
            bg: app.themes.terminalBackground,
            font: .ui(TextSize.row))
    }
    /// The system's label as it is in this look. A step of the label itself would keep the look macOS had as it was
    /// made, which isn't always Kelp's.
    private static func label(dark: Bool) -> NSColor {
        var label = NSColor.labelColor
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            label = label.withAlphaComponent(label.alphaComponent)
        }
        return label
    }
}
