// Who has the keys. What a person types goes where they look, so nothing that comes by itself or late moves them.
import AppKit

extension NSWindow {
    /// Whether nobody has the keys. AppKit gives them to the window once the view that had them is taken out of it.
    package var keysAreFree: Bool { firstResponder == nil || firstResponder === self }
}

/// The keys, asked for by what can't take them yet: a field that isn't on screen, a file still being read. Once it can,
/// they are its own, unless somebody else got them meanwhile.
@MainActor
package struct LateKeys {
    private var asked = false
    private var had: ObjectIdentifier?   // who had them then; nil when the asker wasn't in a window yet
    package init() {}

    package mutating func ask(in window: NSWindow?) {
        (asked, had) = (true, window?.firstResponder.map { ObjectIdentifier($0) })
    }

    /// Whether to take them now. It says so once.
    package mutating func come(in window: NSWindow?) -> Bool {
        defer { asked = false }
        guard asked, let had, let window, !window.keysAreFree else { return asked }
        return window.firstResponder.map { ObjectIdentifier($0) } == had
    }
}
