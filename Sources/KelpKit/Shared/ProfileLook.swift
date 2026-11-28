import AppKit
import Core
import DesignKit

/// How a Kelp profile (`Profile`) shows: its name, and its avatar in its colour with its initials or its icon.
extension Profile {
    /// The name. The default profile's, while it's the one Kelp gave it, in the user's language.
    package var title: String { isDefault && name == Profile.personal.name ? loc(name) : name }

    @MainActor package var avatar: NSImage {
        IconTile.letter(title, hue: color.flatMap(ProjectColor.init)?.hue, symbol: symbol)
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
