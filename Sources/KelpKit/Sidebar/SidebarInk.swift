import AppKit
import Core
import DesignKit

/// The sidebar's colours and font: the terminal's. The list sits on a card in the terminal's background, its text is
/// in the terminal's foreground and its steps (`InkShade`), and in the terminal's font at the chrome's row size, so
/// the column reads as one with the terminals beside it. With the theme left to Ghostty, they come from Ghostty's
/// config. A state that wants you is in orange or red, the system's text shades of them.
struct SidebarInk: Equatable {
    var fg: NSColor, bg: NSColor, font: NSFont
    var bold: NSFont { NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
    func callAsFunction(_ shade: InkShade) -> NSColor { fg.ink(shade) }
    static let asks = NSColor.textOrange, failed = NSColor.textRed

    /// The ink of the theme on show now. A view that draws with it follows `of(_:)` with `track`.
    @MainActor static func of(_ app: AppModel) -> SidebarInk {
        let colors = app.themes.shown?.terminal, ghostty = colors == nil ? GhosttyConfig.load() : nil
        let size = TextSize.of(TextSize.row)
        let family = app.settings[SettingKeys.terminalFontFamily]
        let font =
            [family, ghostty?.fontFamily ?? ""].lazy.compactMap { NSFont(name: $0, size: size) }.first
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let fg = (colors?.foreground ?? ghostty?.foreground).flatMap { NSColor(hex: $0) } ?? .labelColor
        return SidebarInk(fg: fg, bg: app.themes.terminalBackground, font: font)
    }
}

/// The card the sidebar's list sits on, like the editor area's beside it: rounded, with a hairline round it, in the
/// terminal's background.
@MainActor
final class SidebarCard: NSView {
    var ink: SidebarInk? { didSet { needsDisplay = true } }
    var look = WindowLook() { didSet { needsDisplay = true } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = (ink?.bg ?? .textBackgroundColor).cgColor
        layer?.borderColor = (look.border ?? .separatorColor).cgColor
        layer?.borderWidth = look.borderWidth
        layer?.cornerRadius = look.radius
    }
}
