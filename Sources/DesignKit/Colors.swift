import AppKit
import SwiftUI
import os

private let chosenAccent = OSAllocatedUnfairLock<NSColor?>(initialState: nil)
private let chosenGround = OSAllocatedUnfairLock<NSColor?>(initialState: nil)
private let chosenGlass = OSAllocatedUnfairLock(initialState: false)

extension NSColor {
    /// 0xRRGGBB in sRGB.
    public convenience init(hex: Int, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// Parses "#rrggbb" or "rrggbb", as themes and Ghostty's config write colours, with two more digits for alpha. Nil
    /// for anything else.
    public convenience init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6 || digits.count == 8, let value = Int(digits, radix: 16) else { return nil }
        if digits.count == 8 {
            self.init(hex: value >> 8, alpha: CGFloat(value & 0xFF) / 255)
        } else {
            self.init(hex: value)
        }
    }

    /// "#rrggbb" in sRGB, as CSS and themes write it, for the colour as the current appearance has it.
    public var hexString: String {
        guard let srgb = usingColorSpace(.sRGB) else { return "#000000" }
        return String(
            format: "#%02x%02x%02x", Int((srgb.redComponent * 255).rounded()),
            Int((srgb.greenComponent * 255).rounded()),
            Int((srgb.blueComponent * 255).rounded()))
    }

    /// One colour in light appearances, another in dark.
    public static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    /// What needs you: an agent that asks, its mark, its glow. In dark appearances it is an
    /// apricot, not systemOrange: a full amber turns mustard on the panels' dark grey. One orange, everywhere.
    public static let needsYou = dynamic(light: .systemOrange, dark: NSColor(hex: 0xFFB45C))

    /// Status colours for text ("+6 −2", "1 needs you", M/U letters, an error under a field). The system colours are
    /// made for glyphs: as 11 pt text on a light sidebar, systemOrange is 2.1:1 and systemGreen 2.0:1, where text needs
    /// 4.5:1. Light appearances get darker shades (≥ 4.7:1 on the diff list's #E9E9E9). Dark appearances keep the
    /// system colours, except red and purple, which are lighter there, and orange (`needsYou`). The orange is amber, so
    /// M and D don't both read red.
    public static let textOrange = dynamic(light: NSColor(hex: 0xA84B00), dark: needsYou)
    public static let textGreen = dynamic(light: NSColor(hex: 0x1C7332), dark: .systemGreen)
    public static let textRed = dynamic(light: NSColor(hex: 0xCC0014), dark: NSColor(hex: 0xFF6961))
    public static let textPurple = dynamic(light: NSColor(hex: 0x9C27B0), dark: NSColor(hex: 0xE07BFF))
    /// The tag of passwords agents don't know about (Private).
    public static let textPink = dynamic(light: NSColor(hex: 0xB0245A), dark: NSColor(hex: 0xFF9DB8))
    /// What came and isn't with you yet, as Mail's unread dot: a commit a pull would bring. Quiet, where orange calls
    /// for you. Lighter than systemBlue in dark appearances, darker in light ones, for text.
    public static let textBlue = dynamic(light: NSColor(hex: 0x0A5FD0), dark: NSColor(hex: 0x6CB2FF))
    /// The middle of the light that crosses a name in `textBlue` on a dark ground.
    public static let glintBlue = NSColor(hex: 0xF2F8FF)

    /// A git status letter's colour, as Files, Source Control and the diff show it: M amber, U and A green, D and !
    /// red, R and C the accent.
    public static func gitLetter(_ letter: String) -> NSColor {
        switch letter {
        case "!", "D": .textRed
        case "U", "A": .textGreen
        case "R", "C": .themeAccent
        default: .textOrange
        }
    }

    /// The accent, where a glyph or a count must read as the one with something to do (↑3 to push). With the Graphite
    /// accent it is the label's colour, because Graphite's grey came out lighter than the idle arrows beside it and
    /// looked disabled.
    public static let emphasis = NSColor(name: nil) { _ in
        (NSColor.themeAccent.usingColorSpace(.sRGB)?.saturationComponent ?? 1) < 0.1 ? .labelColor : .themeAccent
    }

    /// The accent colour in the chrome: the theme's accent, else the system's. Native controls keep the system's
    /// accent, which nothing can change.
    public static let themeAccent = NSColor(name: nil) { _ in chosenAccent.withLock { $0 } ?? .controlAccentColor }
    public static func setThemeAccent(_ color: NSColor?) { chosenAccent.withLock { $0 = color } }

    /// What the cards Kelp opens stand on (`KelpCard`): the window's own ground, the theme's where it has one. A
    /// see-through ground is left out: a card is opaque.
    public static let cardGround = NSColor(name: nil) { _ in chosenGround.withLock { $0 } ?? .windowBackgroundColor }
    /// The other way round: a sign that calls the eye for a moment stands on ink, with `cardGround` for its words.
    public static let inkGround = dynamic(light: NSColor(hex: 0x2A2A2D), dark: NSColor(hex: 0xF1F1F3))
    /// Whether a card in a window of its own is glass under a veil of that ground (`glassVeil`), as the side panels
    /// are: in the themes whose window is macOS's material.
    public static var cardsAreGlass: Bool { chosenGlass.withLock { $0 } }
    /// How much of what is behind the glass a veil keeps out, so text over it reads on any desktop.
    public static let glassVeil: CGFloat = 0.65
    public static func setCardGround(_ color: NSColor?, glass: Bool = false) {
        chosenGlass.withLock { $0 = glass }
        let opaque = color.flatMap { $0.usingColorSpace(.sRGB) }.map { $0.alphaComponent >= 1 } ?? false
        chosenGround.withLock { $0 = opaque ? color : nil }
    }

    /// A calendar's days, from one with nothing to the fullest (the year on the start page): greys of the ink, so no
    /// day reads as a state. They are opaque, because a day's square is one mark among hundreds, not a fill.
    public static let calendarShades: [NSColor] = zip(
        [0xEFEFEF, 0xCFCFCF, 0xA2A2A2, 0x6C6C6C, 0x2C2C2C], [0x2A2A2A, 0x474747, 0x727272, 0xA6A6A6, 0xE4E4E4]
    ).map { dynamic(light: NSColor(hex: $0), dark: NSColor(hex: $1)) }

    /// The grey fills behind a control or a row: at rest (a field, a chip), under the pointer, and chosen. They
    /// are black in light appearances and white in dark. `labelColor.withAlphaComponent` is fixed to the appearance it
    /// was first read in (white, on a dark Mac), which left every fill invisible on a light theme.
    public static let fillRest = grey(0.05)
    /// The plate of a button that lies on a picture, whatever is in it.
    public static let overPicture = NSColor(hex: 0x141618).withAlphaComponent(0.78)
    /// What of a page lies outside the frame the user drags over it.
    public static let overPage = NSColor(hex: 0x0A0E10).withAlphaComponent(0.32)
    public static let fillHover = grey(0.08)
    public static let fillSelected = grey(0.12)
    /// A step past the chosen grey: an option that's on (`fillSelected`) under the pointer and held.
    public static let fillPressed = grey(0.16)
    /// The accent a bar's main button rests on (`TextButton.isMain`), a step darker under the pointer and held, as the
    /// greys go a step past theirs.
    public static let accentHover = NSColor(name: nil) { _ in darker(themeAccent, 0.12) }
    public static let accentPressed = NSColor(name: nil) { _ in darker(themeAccent, 0.24) }
    private static func darker(_ color: NSColor, _ fraction: CGFloat) -> NSColor {
        color.usingColorSpace(.sRGB)?.blended(withFraction: fraction, of: .black) ?? color
    }
    /// What lies outside a chosen stretch (a timeline's work area): dimmed, more on dark.
    public static let outside = dynamic(
        light: NSColor.black.withAlphaComponent(0.08), dark: NSColor.black.withAlphaComponent(0.35))
    /// A card's fill in a colour someone picked: strong enough to tell apart, quiet enough for the text and marks on
    /// it. Ask for it while drawing, because it's fixed to the current appearance, as `labelColor.withAlphaComponent`
    /// is.
    public static func fillTint(_ color: NSColor) -> NSColor { color.withAlphaComponent(0.16) }
    /// Text offered and not yet put in (the editor's gray text): the text's own `color`, faded.
    public static func offered(_ color: NSColor) -> NSColor { color.withAlphaComponent(0.4) }
    /// A diff's fills: a whole added or removed line, and the words changed in it (stronger). Softer than the system's
    /// green and red, because half a screen of them is read for a long time.
    public static let diffAdded = tint(NSColor(hex: 0x46BE64), 0.13)
    public static let diffRemoved = tint(NSColor(hex: 0xFF6961), 0.13)
    public static let diffAddedWord = tint(NSColor(hex: 0x46BE64), 0.3)
    public static let diffRemovedWord = tint(NSColor(hex: 0xFF6961), 0.3)
    /// What ⌘F found in a table's cells; the match stepped to has the system's `findHighlightColor` whole.
    public static let foundMatch = tint(.findHighlightColor, 0.3)
    /// A merge conflict's sides in the editor, as VS Code shows them: the current side as `diffAdded`, the incoming one
    /// blue.
    public static let conflictIncoming = tint(.systemBlue, 0.14)
    /// What an agent edited, in its work map: a file's block, and the lighter fill of a folder that holds an edit; the
    /// solid mark beside an edited file's name (`agentEditMark`). Blue, because amber is Source Control's "modified"
    /// and orange is kept for an agent that waits for you.
    public static let agentEditMark = NSColor.systemBlue
    public static let agentEdited = tint(.systemBlue, 0.38, dark: 0.55)
    public static let agentEditedFolder = tint(.systemBlue, 0.16, dark: 0.24)
    /// Space that can be freed at no cost (Disk Usage's "Safe to remove"), hatched in the accent so the eye finds it:
    /// the ground, and the stripes drawn over it.
    public static let reclaimGround = tint(.themeAccent, 0.2, dark: 0.28)
    public static let reclaimStripe = tint(.themeAccent, 0.62, dark: 0.65)
    /// `color` at `alpha` (`dark` in a dark appearance, when given), read again in each appearance
    /// (`withAlphaComponent` alone keeps the appearance it was first read in).
    private static func tint(_ color: NSColor, _ alpha: CGFloat, dark: CGFloat? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            var resolved = color
            appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) ?? color }
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return resolved.withAlphaComponent(isDark ? dark ?? alpha : alpha)
        }
    }
    /// A grey that is twice as strong with Increase Contrast (System Settings › Accessibility › Display), as the
    /// system's own fills get.
    private static func grey(_ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let strong = fillAlpha(alpha, highContrast: increaseContrast)
            return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(white: 1, alpha: strong) : NSColor(white: 0, alpha: strong)
        }
    }
    public static func fillAlpha(_ alpha: CGFloat, highContrast: Bool) -> CGFloat { highContrast ? 2 * alpha : alpha }
    /// Whether Increase Contrast is on, so what Kelp draws itself gets the edges and weight the system gives its own
    /// controls.
    public static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
}

/// A git status letter in a word, for VoiceOver, which reads a bare "M" as a letter. It names the letters Files and
/// Source Control show, the ones `NSColor.gitLetter` colours. Nil for anything else (a folder's dot).
public func gitLetterWord(_ letter: String) -> String? {
    switch letter {
    case "M": String(localized: "Modified")
    case "A": String(localized: "Added")
    case "D": String(localized: "Deleted")
    case "R": String(localized: "Renamed")
    case "C": String(localized: "Copied")
    case "U": String(localized: "Untracked")
    case "!": String(localized: "Conflicted")
    default: nil
    }
}

/// The text shades for SwiftUI.
extension Color {
    public static let needsYou = Color(nsColor: .needsYou)
    public static let textOrange = Color(nsColor: .textOrange)
    public static let textGreen = Color(nsColor: .textGreen)
    public static let textRed = Color(nsColor: .textRed)
    public static let textPurple = Color(nsColor: .textPurple)
}
