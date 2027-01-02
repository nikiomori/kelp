import AppKit
import Core
import DesignKit

/// How a Kelp profile (`Profile`) shows: its name, and its avatar in its colour with its initials or its icon.
extension Profile {
    /// The name. The default profile's, while it's the one Kelp gave it, in the user's language.
    package var title: String { isDefault && name == Profile.personal.name ? loc(name) : name }

    /// Its colour's shades: the colour it was given, or else the one its name always gets.
    @MainActor package var hue: IconTile.Hue { color.flatMap(ProjectColor.init)?.hue ?? IconTile.hue(title) }

    /// Its avatar: its icon or initials in its colour on a tint of it, round where a picture stands for a profile
    /// (menus, Settings' tiles, Usage), so it reads apart from a project's icon, a rounded square, beside it.
    @MainActor package var avatar: NSImage {
        let art = IconTile.letter(title, hue: hue, glyph: icon.flatMap { Self.icon($0) })
        let img = NSImage(size: art.size, flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            art.draw(in: rect)
            return true
        }
        img.cacheMode = .never   // the art is drawn again for each appearance
        img.accessibilityDescription = art.accessibilityDescription
        return img
    }

    /// `glyph` in the middle of a square of `side`, cut away around `mark`, a state's mark on its corner, with a clear
    /// ring as a chat's logo has (`AgentFace.cut`). The cut is in the picture, not a mask on the button, because the
    /// mark stands in the button and a mask would cut it too.
    @MainActor @_spi(Window) public func glyph(in side: CGFloat, around mark: NSRect) -> NSImage {
        let glyph = glyph
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let size = glyph.size
            glyph.draw(
                at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: mark.insetBy(dx: -AgentFace.ring, dy: -AgentFace.ring)).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = title
        return img
    }

    /// Its icon, or its initials, alone, for a button or the title bar to tint in its colour (the sidebar's switcher).
    /// The initials are words, so they grow with Text size where the icon doesn't; two letters are a step smaller than
    /// one, as a tile's are.
    @MainActor @_spi(Window) public var glyph: NSImage {
        if let glyph = icon.flatMap({ Self.icon($0) }) {
            glyph.accessibilityDescription = title
            return glyph
        }
        let letters = IconTile.initials(title)
        let font = NSFont.ui(letters.count > 1 ? TextSize.caption : TextSize.body, weight: .semibold)
        let label = NSAttributedString(string: letters, attributes: [.font: font])
        // As tall as the capitals, the baseline at the bottom, so the button centres the letters, not their line.
        let size = NSSize(width: label.size().width.rounded(.up), height: font.capHeight.rounded(.up))
        let img = NSImage(size: size, flipped: false) { _ in
            label.draw(at: NSPoint(x: 0, y: font.descender))
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = title
        return img
    }

    /// The icons a profile can show in place of its initials, in the picker's groups: 24 of Lucide's
    /// (Resources/ProfileIcons), round lines as Kelp's own glyphs are (`Glyph`).
    static var icons: [(title: String, names: [String])] {
        [
            (
                String(localized: "Work"),
                ["briefcase-business", "building-2", "laptop", "chart-column", "wrench", "square-terminal"]
            ),
            (String(localized: "Home and People"), ["house", "user", "users", "heart", "leaf", "coffee"]),
            (
                String(localized: "Learning and Making"),
                ["graduation-cap", "book-open", "paintbrush", "music", "camera", "gamepad-2"]
            ),
            (String(localized: "Places and More"), ["globe", "plane", "mountain-snow", "star", "flag", "zap"])
        ]
    }

    /// The icon it shows, by its name in `icons`. A profile saved before the icons were Lucide's names an SF Symbol
    /// (`symbol` keeps the name it was saved with), read here as the icon that took its place.
    var icon: String? { symbol.map { Self.renamed[$0] ?? $0 } }
    static let renamed = [
        "briefcase": "briefcase-business", "person": "user", "building.2": "building-2",
        "graduationcap": "graduation-cap"
    ]

    /// A pop-up of `profiles`, each with its avatar, `picked` chosen. Its items' `representedObject` are their ids.
    @MainActor static func picker(_ profiles: [Profile], picked: String) -> NSPopUpButton {
        let pop = PointerPopUpButton()
        for profile in profiles {
            pop.addItem(withTitle: profile.title)
            pop.lastItem?.show(profile.avatar.resized(Metrics.appIcon))
            pop.lastItem?.representedObject = profile.id
            if profile.id == picked { pop.select(pop.lastItem) }
        }
        pop.sizeToFit()
        return pop
    }
}

extension NSPopUpButton {
    /// The profile id of the item picked in a `Profile.picker`.
    var pickedProfile: String? { selectedItem?.representedObject as? String }
}
