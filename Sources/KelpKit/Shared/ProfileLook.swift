import AppKit
import Core

/// How a Kelp profile (`Profile`) shows: its name, and its avatar in its colour with its initials or its icon.
extension Profile {
    /// The name. The default profile's, while it's the one Kelp gave it, in the user's language.
    var title: String { isDefault && name == Profile.personal.name ? loc(name) : name }

    @MainActor var avatar: NSImage {
        IconTile.letter(title, hue: color.flatMap(ProjectColor.init)?.hue, symbol: symbol)
    }

    /// The icons a profile can show in place of its initials.
    static let symbols = ["briefcase", "house", "person", "building.2", "graduationcap", "star", "heart", "leaf"]
}
