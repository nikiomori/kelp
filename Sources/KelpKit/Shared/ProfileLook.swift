import AppKit
import Core
import DesignKit

/// How a Kelp profile (`Profile`) shows: its name, and its avatar in its colour with its initials or its icon.
extension Profile {
    /// The name. The default profile's, while it's the one Kelp gave it, in the user's language.
    package var title: String { isDefault && name == Profile.personal.name ? loc(name) : name }

    /// Its colour's shades: the colour it was given, or else the one its name always gets.
    @MainActor var hue: IconTile.Hue { color.flatMap(ProjectColor.init)?.hue ?? IconTile.hue(title) }

    /// Its avatar: its icon or initials in its colour on a tint of it, round wherever a profile shows (the title bar,
    /// menus, Settings), so it reads apart from a project's icon, a rounded square, beside it.
    @MainActor package var avatar: NSImage {
        let art = IconTile.letter(title, hue: hue, symbol: symbol)
        let img = NSImage(size: art.size, flipped: false) { rect in
            NSBezierPath(ovalIn: rect).addClip()
            art.draw(in: rect)
            return true
        }
        img.cacheMode = .never   // the art is drawn again for each appearance
        img.accessibilityDescription = art.accessibilityDescription
        return img
    }

    /// Its icon, or its initials, alone, for a button to tint (the sidebar's switcher). The initials are words, so
    /// they grow with Text size where the icon doesn't; two letters are a step smaller than one, as a tile's are.
    @MainActor var glyph: NSImage {
        if let symbol { return .symbol(symbol, title) }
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

    /// The icons a profile can show in place of its initials.
    static let symbols = ["briefcase", "house", "person", "building.2", "graduationcap", "star", "heart", "leaf"]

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
