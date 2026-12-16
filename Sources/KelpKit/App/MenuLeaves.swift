import AppKit

extension NSMenu {
    /// Every item that does something, each with the items whose submenus lead to it, outermost first. The system's
    /// Services are left out: they are other apps' actions, not Kelp's commands.
    @MainActor func leaves() -> [(item: NSMenuItem, path: [NSMenuItem])] {
        items.filter { !$0.isSeparatorItem }.flatMap { item -> [(item: NSMenuItem, path: [NSMenuItem])] in
            guard let submenu = item.submenu else { return [(item, [])] }
            guard submenu !== NSApp.servicesMenu else { return [] }
            return submenu.leaves().map { ($0.item, [item] + $0.path) }
        }
    }

    /// Gives the key `event` to the next enabled item that has it after command `id`, for a command with nothing to do
    /// here (⌘S is Save in a tab that saves and Show Sidebar elsewhere, and the menu bar gives a key only to the first
    /// item that has it). Returns false when there is no key or no such item.
    @MainActor package func passOn(_ event: NSEvent?, from id: String) -> Bool {
        guard let event, event.type == .keyDown,
            let item = leaves().map(\.item).first(where: {
                $0.identifier?.rawValue != id && $0.answers(event)
                    && (($0.target as? NSMenuItemValidation)?.validateMenuItem($0) ?? $0.isEnabled)
            }),
            let action = item.action
        else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }
}

extension NSMenuItem {
    /// Whether this item's shortcut is the key `event` was pressed with. An upper-case key equivalent holds shift.
    func answers(_ event: NSEvent) -> Bool {
        let key = keyEquivalent, shift: NSEvent.ModifierFlags = key != key.lowercased() ? .shift : []
        let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        return !key.isEmpty && key.lowercased() == event.charactersIgnoringModifiers?.lowercased()
            && keyEquivalentModifierMask.union(shift).intersection(mask) == event.modifierFlags.intersection(mask)
    }
}
