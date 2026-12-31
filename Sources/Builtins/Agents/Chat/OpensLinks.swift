import SwiftUI

/// Opens a link in the chat's words. Made once: a new action with each update of the chat's view would be news to every
/// text in it.
struct OpensLinks: ViewModifier {
    let model: ChatModel, field: ChatField.Handle

    func body(content: Content) -> some View {
        content.environment(
            \.openURL,
            OpenURLAction { url in
                open(url)
                return .handled
            })
    }
    /// The click gave the keys to the words and selected none of them, so they go back to the field.
    func open(_ url: URL) {
        field.written.focus(atEnd: false)
        model.open(url)
    }
}
