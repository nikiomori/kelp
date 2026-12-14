import AppKit
import TestSupport
import Testing

@testable import TerminalKit

/// A window that is key as the test says, and posts what AppKit posts when that changes. Never shown.
private final class SaidKeyWindow: NSWindow {
    var key = true
    override var isKeyWindow: Bool { key }
    func front(_ on: Bool) {
        key = on
        NotificationCenter.default.post(
            name: on ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: self)
    }
}

/// Secure Keyboard Entry is on while a terminal that asks for it (its program at a password prompt, or Edit › Secure
/// Keyboard Entry on) has the keyboard in the key window, and off once none does. macOS hears an Enable and a Disable
/// in turn, never two Enables, whatever comes and goes. Each row is a fresh window around the same two terminals.
@Test @MainActor func secureInputIsHeldWhileATerminalThatAsksHasTheKeys() throws {
    let rows: [(steps: [String], on: [Bool])] = [
        (["prompt", "focus", "resign key", "become key", "line sent"], [false, true, false, true, false]),
        (["focus", "always on", "always off"], [false, true, false]),
        (["prompt", "focus", "other takes the keys", "back"], [false, true, false, true]),
        (["always on", "focus", "other takes the keys", "other leaves"], [false, true, true, false]),
        (["prompt", "focus", "leaves the window"], [false, true, false]),
        (["prompt", "resign key", "focus"], [false, false, false])
    ]
    let system = SecureInput.turn
    var calls: [Bool] = []
    SecureInput.turn = { calls.append($0) }
    defer {
        SecureInput.always = false
        SecureInput.turn = system
    }
    let v = GhosttyTerminalView(command: "/bin/cat", cwd: tmp().path)
    let other = GhosttyTerminalView(command: "/bin/cat", cwd: tmp().path)
    for (steps, on) in rows {
        let w = SaidKeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: true)
        for view in [v, other] { w.contentView?.addSubview(view) }
        var seen: [Bool] = []
        for step in steps {
            switch step {
            case "prompt": v.hidesTyping = true
            case "line sent": v.hidesTyping = false
            case "focus", "back": w.makeFirstResponder(v)
            case "other takes the keys": w.makeFirstResponder(other)
            case "other leaves": other.removeFromSuperview()
            case "leaves the window": v.removeFromSuperview()
            case "resign key": w.front(false)
            case "become key": w.front(true)
            case "always on": SecureInput.always = true
            case "always off": SecureInput.always = false
            default: Issue.record("no step \(step)")
            }
            seen.append(SecureInput.isOn)
        }
        #expect(seen == on, "\(steps)")
        // Gone from the window, nothing holds it: every Enable has had its Disable, one after the other.
        for view in [v, other] { view.removeFromSuperview() }
        #expect(!SecureInput.isOn, "\(steps)")
        #expect(calls == (0..<calls.count).map { $0 % 2 == 0 } && calls.count % 2 == 0, "\(steps): \(calls)")
        v.hidesTyping = false
        SecureInput.always = false
        calls = []
    }
}
