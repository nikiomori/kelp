import AppKit
import Carbon.HIToolbox
@_spi(Window) import KelpKit

/// ⌘-shortcuts on a non-Latin layout (Russian, Greek, Hebrew…). A ⌘ key that comes in with a non-Latin letter is passed
/// on as the letter that key types on the user's Latin layout (⌘Ц is ⌘W, ⌘С is ⌘C), so menus, the terminal's own
/// bindings and text views all see the shortcut they know, as in most Mac apps.
@MainActor
enum LatinShortcuts {
    static func install() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // ⌃ with the key over Tab goes between the window's places, whatever the layout has there.
            if event.keyCode == UInt16(kVK_ANSI_Grave), event.charactersIgnoringModifiers != "`",
                event.modifierFlags.intersection([.command, .shift, .option, .control]) == .control
            {
                return retyped(event, as: "`")
            }
            guard event.modifierFlags.contains(.command), let typed = event.charactersIgnoringModifiers,
                typed.unicodeScalars.contains(where: isLetterOfAnotherScript), let latin = latin(event)
            else { return event }
            return retyped(event, as: latin)
        }
    }

    private static func retyped(_ event: NSEvent, as latin: String) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: event.locationInWindow, modifierFlags: event.modifierFlags,
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil, characters: latin,
            charactersIgnoringModifiers: latin, isARepeat: event.isARepeat, keyCode: event.keyCode) ?? event
    }

    /// Whether the key's character is a letter of another script: true for ⌘Ц, false for ⌘↓, because arrows and other
    /// function keys come as private-use characters (NSUpArrowFunctionKey…).
    static func isLetterOfAnotherScript(_ scalar: Unicode.Scalar) -> Bool {
        !scalar.isASCII && !(0xF700...0xF8FF).contains(scalar.value)
    }

    /// The character this key types on the current ASCII-capable layout (shift kept, other modifiers dropped).
    static func latin(_ event: NSEvent) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> String? in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var dead: UInt32 = 0, length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let shift = event.modifierFlags.contains(.shift) ? UInt32(shiftKey >> 8) & 0xFF : 0
            let status = UCKeyTranslate(
                layout, event.keyCode, UInt16(kUCKeyActionDisplay), shift, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
            return status == noErr && length > 0 ? String(utf16CodeUnits: chars, count: length) : nil
        }
    }
}
