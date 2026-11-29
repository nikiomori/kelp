import SwiftUI

/// A text field that hands its text on when editing ends (↩ or leaving the field), like a Mac preference, not on every
/// keystroke. A change arriving from elsewhere (the CLI, an agent) shows unless the field is being edited. Bordered, as
/// the number fields are, because borderless in a grouped form an empty field (Branch prefix) didn't show at all.
public struct CommitField: View {
    private let title: LocalizedStringKey
    @Binding private var text: String
    private let prompt: Text?
    @State private var draft = ""
    @FocusState private var editing: Bool

    public init(_ title: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
    }

    public var body: some View {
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

/// A text setting's row: its name, and its field (`CommitField`) at the one width every Settings page gives a text
/// field (`Metrics.settingField`), ending on the row's trailing edge as the switches do. The two are centred on each
/// other: by baseline, the name rode above the field's text.
public struct SettingField: View {
    private let title: LocalizedStringKey
    @Binding private var text: String
    private let prompt: Text?

    public init(_ title: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
    }

    public var body: some View {
        LabeledContent {
            CommitField(title, text: $text, prompt: prompt).labelsHidden().settingFieldWidth()
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
        } label: {
            Text(title).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
        }
    }
}

extension View {
    /// A Settings text field's width (`Metrics.settingField`), its border ending where the row's switches end: a
    /// bordered field draws its border `gapTight` inside its frame, where its switches draw to theirs.
    public func settingFieldWidth() -> some View {
        frame(width: Metrics.settingField).padding(.trailing, -Metrics.gapTight)
    }
}
