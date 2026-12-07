import AppKit

/// The steps of one text colour, for chrome drawn in a theme's own ink (the sidebar, in the terminal's colours): the
/// text itself, then quieter steps of it, down to the wash under the pointer. Ask for one with `NSColor.ink(_:)`.
public enum InkShade: Double, Sendable, CaseIterable {
    case full = 1
    case line = 0.72   // a second line under a name
    case shimmer = 0.62   // a working name between the bright passes that cross it
    case dim = 0.56   // a quiet name, an icon
    case other = 0.45   // the dotted line under what another pane shows
    case faint = 0.32   // a branch, a time, the marks of a window behind
    case guide = 0.14   // the hairline down a parent's children
    case hover = 0.045   // the wash under the pointer
    case band = 0.035   // behind a project on another machine
}

extension NSColor {
    /// This colour at one of the ink's steps.
    public func ink(_ shade: InkShade) -> NSColor { withAlphaComponent(alphaComponent * shade.rawValue) }
}
