import AppKit
import Carbon.HIToolbox

/// Secure Keyboard Entry: while it is on, other apps can't read the keys typed. A terminal asks for it while it has
/// the keyboard in the key window, and only while its program waits for a password (`GhosttyTerminalView.hidesTyping`)
/// or Edit › Secure Keyboard Entry is on (`always`). macOS counts each `EnableSecureEventInput`, so this process holds
/// at most one: on when the first terminal asks, off when the last one lets go, in whatever order they come and go.
@MainActor
public enum SecureInput {
    /// Edit › Secure Keyboard Entry: every terminal asks, not only one at a password prompt.
    public static var always = false {
        didSet {   // the terminal with the keyboard asks again (there is none before libghostty starts)
            guard GhosttyRuntime.started else { return }
            for terminal in GhosttyRuntime.shared.surfaces.allObjects { terminal.followSecureInput() }
        }
    }
    /// Whether this process holds it on now.
    public private(set) static var isOn = false
    private static var asking: Set<ObjectIdentifier> = []
    /// Turns it on or off: the system's calls, or a test's count.
    static var turn: (Bool) -> Void = { _ = $0 ? EnableSecureEventInput() : DisableSecureEventInput() }

    static func set(_ terminal: ObjectIdentifier, asks: Bool) {
        if asks { asking.insert(terminal) } else { asking.remove(terminal) }
        let on = !asking.isEmpty
        guard on != isOn else { return }
        isOn = on
        turn(on)
    }
}

extension GhosttyTerminalView {
    /// Asks for secure input, or lets go of it, by where the keyboard is now. `focused` is passed while AppKit hands
    /// the keyboard over, when the window's first responder isn't this view yet, or still is.
    func followSecureInput(focused: Bool? = nil) {
        let focused = focused ?? (window?.firstResponder === self)
        let asks = focused && window?.isKeyWindow == true && (SecureInput.always || hidesTyping)
        SecureInput.set(ObjectIdentifier(self), asks: asks)
    }
}
