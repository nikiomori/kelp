import AppKit

/// What an assistive app is told of `view`, from top to bottom: SwiftUI's texts and buttons are no views of their own.
@MainActor func spoken(in view: NSView) -> [NSObject] {
    func set(_ on: Bool) {
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on),
            with: "AXEnhancedUserInterface")
    }
    func all(_ element: NSObject) -> [NSObject] {
        [element] + (element.value(forKey: "accessibilityChildren") as? [NSObject] ?? []).flatMap(all)
    }
    set(true)
    defer { set(false) }
    return all(view)
}

@MainActor extension NSObject {
    /// What a button is called, or a text says.
    var spokenWords: String? {
        value(forKey: "accessibilityLabel") as? String ?? value(forKey: "accessibilityValue") as? String
    }
    /// Where it is on the screen.
    var spokenFrame: NSRect { (value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero }

    func spokenPress() { _ = perform(NSSelectorFromString("accessibilityPerformPress")) }
}
