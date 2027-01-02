import AppKit

/// What the shell asks of the app's delegate, which stands with the window in a module above it.
@objc @MainActor
@_spi(Window) public protocol AppActions {
    /// Runs the command that a menu item's identifier names.
    func runCommand(_ sender: Any?)
    /// Opens a new copy of Kelp, then quits this one.
    func relaunch()
}

/// Whether the user chose to quit some other way than Quit (Relaunch, Install Update), so "Quit Kelp?" isn't asked.
@MainActor
@_spi(Window) public enum Quitting {
    package static var isChosen = false
}
