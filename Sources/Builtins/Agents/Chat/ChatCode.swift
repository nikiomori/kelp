import DesignKit
import EditorKit
import KelpKit
import SwiftUI

extension EnvironmentValues {
    /// The menu of the message that a block of code is in: it goes on under the code's own.
    @Entry var messageMenu: AnyView?
}

/// A block of code in the editor's colours. Pointing at it shows its language and a button that copies it.
struct ChatCode: View {
    let text: String
    var language: String?
    let needle: String, model: ChatModel
    @Environment(\.messageMenu) private var messageMenu
    @State private var pointed = false
    @State private var inked = Inked()

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(ChatWords.marked(inked.text(text, language), needle)).font(.uiMono(TextSize.row)).fixedSize()
                .padding(Metrics.inset)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        )
        .overlay(alignment: .topTrailing) {
            HStack(spacing: Metrics.gapTight) {
                if let language {
                    Text(verbatim: LanguageName.of(inked.id ?? language)).font(.ui(TextSize.row))
                        .foregroundStyle(.secondary).padding(.leading, Metrics.gapWide).textSelection(.disabled)
                }
                Button {
                    copyText(text)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(IconButtonStyle(String(localized: "Copy Code"), size: .row))
            }
            .floatingCard(radius: Metrics.radiusSM)
            .padding(Metrics.gap).opacity(pointed ? 1 : 0)
        }
        .onHover { pointed = $0 }
        .contextMenu {
            Button(String(localized: "Copy Code")) { copyText(text) }
            messageMenu
        }
    }

    /// The coloured text, kept while the block is drawn again (the pointer comes, find marks a word), so it's parsed
    /// once. It is parsed as it's drawn, so it never shows plain first.
    @MainActor final class Inked {
        /// Longer code stays plain, as parsing it would hold the page up.
        static let longest = 20_000
        private var of: (text: String, language: String?, colors: [String: NSColor])?
        private var made = AttributedString()
        private(set) var id: String?

        func text(_ text: String, _ language: String?) -> AttributedString {
            let colors = CodeEditor.syntaxColors
            if let of, of.text == text, of.language == language, of.colors == colors { return made }
            of = (text, language, colors)
            made = AttributedString(text)
            guard let grammar = language.flatMap(CodeGrammar.init(named:)) else {
                id = nil
                return made
            }
            id = grammar.id
            guard text.utf16.count <= Self.longest else { return made }
            for (range, name) in grammar.highlights(text) {
                guard let color = colors[name] ?? colors[String(name.prefix { $0 != "." })],
                    let range = Range(range, in: made)
                else { continue }
                made[range].foregroundColor = Color(nsColor: color)
            }
            return made
        }
    }
}
