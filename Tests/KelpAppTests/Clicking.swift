import AppKit

/// Clicks a button as a person would: it takes its next state if it shows one (a checkbox, a toggle), then sends its
/// action. Not `performClick`, whose highlight runs AppKit's own event loop: once that has run, an event from the
/// window server stops the test's main run loop, and the test process quits there with exit code 0 and no summary.
@MainActor func click(_ button: NSButton) {
    if (button.cell as? NSButtonCell)?.showsStateBy.isEmpty == false { button.setNextState() }
    button.sendAction(button.action, to: button.target)
}
