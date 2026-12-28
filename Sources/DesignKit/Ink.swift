import AppKit

/// The steps of one text colour, for chrome drawn in a theme's own ink (the sidebar, in the terminal's colours): the
/// text itself, then quieter steps of it, down to the band behind another machine's projects. Ask for one with
/// `NSColor.ink(_:)`.
public enum InkShade: Double, Sendable, CaseIterable {
    case full = 1
    case line = 0.72   // a second line under a name
    case dim = 0.7   // a quiet name, an icon
    case shimmer = 0.62   // working words standing still, under Reduce Motion
    case faint = 0.6   // a branch, a time, the marks of a window behind
    case beside = 0.55   // the buttons in the strip of a chat you aren't in
    case other = 0.45   // the dotted line under what another pane shows, and the controls of its chat
    case guide = 0.14   // the hairline down a parent's children
    case band = 0.035   // behind a project on another machine
}

extension InkShade {
    /// How much of working words shows between the lights that cross them (`rest`) and in a light's middle (`light`).
    /// On a dark ground the words are dimmed and the light is bright. On a light one the light is bright too: a pale
    /// glint over words in full ink. A dark light there needed words too pale to read, or couldn't be seen.
    public static func working(dark: Bool) -> (rest: Double, light: Double) { dark ? (0.44, 1) : (1, 0.2) }
}

extension NSColor {
    /// This colour at one of the ink's steps.
    public func ink(_ shade: InkShade) -> NSColor { withAlphaComponent(alphaComponent * shade.rawValue) }
}
