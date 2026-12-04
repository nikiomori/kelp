import AppKit
import Core
import DesignKit

extension QuickOpen {
    /// Returns what a setting can be set to: the values and their names.
    func choices(_ spec: SettingSpec) -> [(JSONValue, String)] {
        switch spec.type {
        case .boolean: return [(.bool(true), String(localized: "On")), (.bool(false), String(localized: "Off"))]
        case .number:
            return (spec.options ?? []).compactMap(Double.init).map { v -> (JSONValue, String) in
                let whole = v == v.rounded()
                return (
                    whole ? .int(Int(v)) : .double(v),
                    SettingRow.label(spec.key, whole ? String(Int(v)) : String(v), app)
                )
            }
        default: return SettingRow.options(spec).map { (.string($0), SettingRow.label(spec.key, $0, app)) }
        }
    }

    /// Returns a color theme's row detail (light or dark) and a tile of its colors (Match System shows both of its
    /// themes).
    func themeLook(_ id: String) -> (String, NSImage?) {
        let themes = app.themes.themes
        switch id {
        case "auto":
            let pair = [false, true].compactMap { dark in themes.first { $0.id == app.themes.matched(dark: dark) } }
            let names = pair.map(\.name)
            return (
                pair.map(\.id) == ["kelp.light", "kelp.dark"] || names.count < 2
                    ? String(localized: "Kelp Light or Dark, as macOS is")
                    : String(localized: "\(names[0]) or \(names[1]), as macOS is"),
                Self.swatch(pair)
            )
        case "ghostty": return (String(localized: "The terminal keeps your Ghostty colors"), nil)
        default:
            guard let theme = themes.first(where: { $0.id == id }) else { return ("", nil) }
            return (
                theme.appearance == "light" ? String(localized: "Light") : String(localized: "Dark"),
                Self.swatch([theme])
            )
        }
    }

    /// Draws themes side by side in an 18 pt tile. Each shows its background with two lines of "text" in its foreground
    /// and blue.
    static func swatch(_ themes: [Theme]) -> NSImage {
        func color(_ hex: String?) -> NSColor { hex.flatMap { NSColor(hex: $0) } ?? .gray }
        return NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            NSGraphicsContext.saveGraphicsState()
            tile.addClip()
            let stripe = rect.width / CGFloat(max(themes.count, 1))
            for (index, theme) in themes.enumerated() {
                let left = CGFloat(index) * stripe, terminal = theme.terminal
                color(terminal?.background).setFill()
                NSRect(x: left, y: 0, width: stripe, height: rect.height).fill()
                color(terminal?.foreground).setFill()
                NSRect(x: left + 3, y: 5, width: (stripe - 6) * 0.9, height: 2).fill()
                color(terminal?.palette?.dropFirst(4).first).setFill()
                NSRect(x: left + 3, y: 10, width: (stripe - 6) * 0.6, height: 2).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            NSColor.separatorColor.setStroke()
            tile.stroke()
            return true
        }
    }
}
