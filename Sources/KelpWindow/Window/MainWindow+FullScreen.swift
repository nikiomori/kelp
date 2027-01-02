import AppKit
@_spi(Window) import KelpKit

/// A window left in full screen, by a quit or an update's relaunch, comes back in full screen.
extension MainWindowController {
    static let fullScreenKey = "main.fullScreen"

    /// Notes at quit whether the window is in full screen. Quitting doesn't take it out first, so this is how it was
    /// left.
    static func noteFullScreen(_ window: NSWindow?, in defaults: UserDefaults = .standard) {
        defaults.set(window?.styleMask.contains(.fullScreen) == true, forKey: fullScreenKey)
    }

    /// Puts the window, just shown, back in full screen when it was left there. A snapshot's window stays a scene.
    static func comeBackInFullScreen(_ window: NSWindow?, from defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: fullScreenKey), ProcessInfo.processInfo.environment["KELP_SNAPSHOT"] == nil,
            let window, !window.styleMask.contains(.fullScreen)
        else { return }
        window.toggleFullScreen(nil)
    }
}
