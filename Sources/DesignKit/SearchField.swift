import AppKit
import SwiftUI

/// The search field of a Settings page (the library, the languages), in SwiftUI: the system's search field with its
/// glyph and its clear button, as the Settings sidebar's own search is drawn. It filters as it's typed in.
public struct SearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String

    public init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }

    public func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        return field
    }
    public func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }
    public func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor public final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        public func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}
