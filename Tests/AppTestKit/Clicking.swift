import AppKit

/// Clicks a button as a person would: it takes its next state if it shows one (a checkbox, a toggle), then sends its
/// action. Not `performClick`, whose highlight runs AppKit's own event loop: once that has run, an event from the
/// window server stops the test's main run loop, and the test process quits there with exit code 0 and no summary.
@MainActor func click(_ button: NSButton) {
    if (button.cell as? NSButtonCell)?.showsStateBy.isEmpty == false { button.setNextState() }
    button.sendAction(button.action, to: button.target)
}

/// Says which window has a sheet that came up since this was called. One that another test left isn't this test's to
/// answer: what this test asked would wait for ever then.
@MainActor func windowAsking() -> @MainActor () -> NSWindow? {
    let before = NSApp.windows.compactMap(\.attachedSheet)
    return {
        NSApp.windows.first { window in
            window.attachedSheet.map { sheet in !before.contains { $0 === sheet } } ?? false
        }
    }
}

/// The windows on screen and what each asks, for a test whose own question didn't come up: a window that shows one
/// already keeps the next waiting.
@MainActor func windowsAsking() -> String {
    func words(_ view: NSView) -> [String] {
        [(view as? NSTextField)?.stringValue].compactMap(\.self) + view.subviews.flatMap(words)
    }
    return NSApp.windows.filter { $0.isVisible || $0.attachedSheet != nil }.map { window in
        let asks = window.attachedSheet.map {
            "\(type(of: $0)) " + ($0.contentView.map(words) ?? []).joined(separator: " ")
        }
        return "\(type(of: window)) “\(window.title)” visible \(window.isVisible), key \(window.isKeyWindow), "
            + "main \(window.isMainWindow) or could be \(window.canBecomeMain), asks: \(asks ?? "nothing")"
    }.joined(separator: "\n")
}

/// The Undo button on the banner that says `words`, in whichever window shows banners.
@MainActor func undoButton(on words: String) -> NSButton? {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    for label in NSApp.windows.compactMap(\.contentView).flatMap(all).compactMap({ $0 as? NSTextField })
    where label.stringValue == words {
        var card = label.superview
        while let view = card {
            if let undo = all(view).compactMap({ $0 as? NSButton }).first(where: { $0.title == "Undo" }) { return undo }
            card = view.superview
        }
    }
    return nil
}
