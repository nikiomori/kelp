import AppKit

extension CALayer {
    /// Paints a raised plate on a `fillHover` track (a chosen profile), for `view` in its drawing appearance: as the
    /// sidebar's chosen row, white and lifted by a hairline shadow in light, lighter than the track in dark; quieter
    /// while another window is in front; edged under Increase Contrast.
    @MainActor public func paintRaisedPlate(in view: NSView) {
        let dark = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let key = view.window?.isKeyWindow ?? true
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        backgroundColor = NSColor.white.withAlphaComponent(dark ? (key ? 0.2 : 0.1) : (key ? 1 : 0.6)).cgColor
        shadowOpacity = !dark && key ? 1 : 0
        shadowColor = NSColor.black.withAlphaComponent(0.18).cgColor
        shadowRadius = 1
        shadowOffset = CGSize(width: 0, height: -0.5)
        borderWidth = contrast ? 1 : 0
        borderColor = (dark ? NSColor.white : .black).withAlphaComponent(dark ? 0.35 : 0.25).cgColor
    }
}
