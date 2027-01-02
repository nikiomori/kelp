import AppKit

extension NSMenu {
    /// Every item that does something, each with the items whose submenus lead to it, outermost first. The system's
    /// Services are left out: they are other apps' actions, not Kelp's commands.
    @MainActor @_spi(Window) public func leaves() -> [(item: NSMenuItem, path: [NSMenuItem])] {
        items.filter { !$0.isSeparatorItem }.flatMap { item -> [(item: NSMenuItem, path: [NSMenuItem])] in
            guard let submenu = item.submenu else { return [(item, [])] }
            guard submenu !== NSApp.servicesMenu else { return [] }
            return submenu.leaves().map { ($0.item, [item] + $0.path) }
        }
    }
}

/// The menu bar. A key may stand on several items, where it means something else in each place (⌘S is Save in a tab
/// that saves and Show Sidebar elsewhere): the first that can run has it. NSMenu gives it to the first of all, which
/// then does nothing.
@_spi(Window) public final class MenuBar: NSMenu {
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        nonisolated(unsafe) let bar = self, event = event   // AppKit asks on the main thread
        let ran = MainActor.assumeIsolated { () -> Bool in
            let having = bar.leaves().map(\.item).filter { $0.answers(event) }
            guard having.count > 1,
                let first = having.first(where: {
                    $0.menu?.update()
                    return $0.takesKeys && $0.isEnabled
                }), let action = first.action
            else { return false }
            return NSApp.sendAction(action, to: first.target, from: first)
        }
        return ran || super.performKeyEquivalent(with: event)
    }
}

extension NSMenuItem {
    /// A hidden item gives its key away, unless it is there for the key alone.
    var takesKeys: Bool { !isHidden || allowsKeyEquivalentWhenHidden }

    /// Whether this item's shortcut is the key `event` was pressed with. An upper-case key equivalent holds shift.
    func answers(_ event: NSEvent) -> Bool {
        let key = keyEquivalent, shift: NSEvent.ModifierFlags = key != key.lowercased() ? .shift : []
        let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        return !key.isEmpty && key.lowercased() == event.charactersIgnoringModifiers?.lowercased()
            && keyEquivalentModifierMask.union(shift).intersection(mask) == event.modifierFlags.intersection(mask)
    }
}
