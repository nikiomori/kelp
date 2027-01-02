import AppKit
import Core

/// A mark a built-in puts on a row: the machine an agent runs a command in, the page it drives, or the CI of its
/// workspace on its tile in the Dock strip. It is read under observation, so it must not do work. Each reader shows
/// only the places it has.
package struct RowMark: Equatable {
    /// Where a mark shows. `chip`: on an agent's sidebar row, in place of the chip, when the row has no goal or command
    /// of its own to show. `button`: on an agent's sidebar row, as a button of its own beside the dots, in `tint` and
    /// glowing in `glow`, where a click runs `open`. `tile`: in the corner of the Dock strip's tile for an agent in the
    /// workspace, with a menu that offers `open` under `tip`. `tab`: after
    /// the name on the agent's own tab, in `tint`, where a click runs `open`.
    package enum Place: Sendable { case chip, button, tile, tab }
    package let place: Place
    /// An SF Symbol name. When it is nil, `view` makes a mark the built-in draws itself (Git's CI mark) when the mark
    /// is shown.
    @_spi(Window) public let symbol: String?
    package let view: (@MainActor () -> NSView)?
    @_spi(Window) public let tint: NSColor?, glow: NSColor?
    package let tip: String
    /// The subagents whose dots the mark lights on the agent's row (those acting on a page), and the colour it uses.
    @_spi(Window) public let lights: Set<String>, lightColor: NSColor?
    package let open: (@MainActor () -> Void)?
    /// A key for what a `view` shows (CI's state), so a reader can tell when it changed.
    package let key: String
    /// Whether a small check stands after the symbol of a `tab` mark.
    package let checked: Bool
    package init(
        _ place: Place, symbol: String? = nil, view: (@MainActor () -> NSView)? = nil, tint: NSColor? = nil,
        glow: NSColor? = nil, tip: String, lights: Set<String> = [], lightColor: NSColor? = nil, key: String = "",
        checked: Bool = false, open: (@MainActor () -> Void)? = nil
    ) {
        self.place = place
        self.symbol = symbol
        self.view = view
        self.tint = tint
        self.glow = glow
        self.tip = tip
        self.lights = lights
        self.lightColor = lightColor
        self.key = key
        self.checked = checked
        self.open = open
    }
    /// Compares what shows, leaving the closures aside.
    package static func == (a: RowMark, b: RowMark) -> Bool {
        (a.place, a.symbol, a.tint, a.glow, a.tip) == (b.place, b.symbol, b.tint, b.glow, b.tip)
            && (a.lights, a.lightColor, a.key, a.checked) == (b.lights, b.lightColor, b.key, b.checked)
    }
}
