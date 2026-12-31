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
    @AppStorage(CodeWrap.key) private var wraps = false
    @State private var inked = Inked()

    var body: some View {
        let files = ChatPatch.all(text, language)
        Group {
            if !files.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    ForEach(Array(files.enumerated()), id: \.offset) { _, file in changed(file) }
                }
                .padding(.vertical, Metrics.gapWide)
            } else if wraps {
                code
            } else {
                ChatSideways { code }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .fillRest))
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
        .blockTools(
            files.isEmpty ? language.map { LanguageName.of(inked.id ?? $0) } : nil, wraps: $wraps,
            copy: String(localized: "Copy Code")
        ) { text }
    }

    private var code: some View {
        Text(ChatWords.marked(inked.text(text, language), needle)).font(.chatMono(TextSize.row))
            .fixedSize(horizontal: !wraps, vertical: true).padding(Metrics.inset)
    }

    private func changed(_ file: ChatPatch) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if let path = file.path {
                HStack(spacing: Metrics.gapWide) {
                    Text(verbatim: (path as NSString).lastPathComponent).font(.chat(TextSize.row, weight: .medium))
                        .help(path)
                    ChatCounts(
                        added: file.lines.count { $0.line.kind == .add },
                        removed: file.lines.count { $0.line.kind == .del }
                    )
                    .font(.chat(TextSize.row).monospacedDigit())
                }
                .padding(.horizontal, Metrics.inset)
            }
            ChatDiffLines(lines: file.lines, path: file.path, inset: Metrics.inset, wraps: wraps, needle: needle)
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
