import SwiftUI

/// A text field that hands its text on when editing ends (↩ or leaving the field), like a Mac preference, not on every
/// keystroke. A change arriving from elsewhere (the CLI, an agent) shows unless the field is being edited. Bordered, as
/// the number fields are, because borderless in a grouped form an empty field (Branch prefix) didn't show at all.
package struct CommitField: View {
    private let title: LocalizedStringKey
    @Binding private var text: String
    private let prompt: Text?
    @State private var draft = ""
    @FocusState private var editing: Bool

    package init(_ title: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
    }

    package var body: some View {
        TextField(title, text: $draft, prompt: prompt)
            .textFieldStyle(.roundedBorder)
            .focused($editing)
            .onSubmit(commit)
            .onAppear { draft = text }
            .onDisappear(perform: commit)   // saves when the window closed while typing
            .onChange(of: editing) { _, now in if !now { commit() } }
            .onChange(of: text) { _, now in if !editing { draft = now } }
    }

    private func commit() {
        if draft != text { text = draft }
    }
}
