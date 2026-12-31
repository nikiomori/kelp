import Core
import DesignKit
import SwiftUI

/// What a chat on a task begins with: the task by its name, what is wanted, and the words of the user's it came from.
struct ChatTask: View {
    let brief: TaskBrief, needle: String

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            line(brief.title).font(.ui(TextSize.reading, weight: .semibold))
            line(brief.words).font(.ui(TextSize.reading)).lineSpacing(Metrics.readingGap)
            line(wrote).font(.ui(TextSize.row)).foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([String(localized: "You"), brief.title, brief.words, wrote].joined(separator: ": "))
        .accessibilityAddTraits(.isHeader)
    }

    private var wrote: String { String(localized: "You wrote: “\(brief.wrote)”") }
    private func line(_ words: String) -> some View {
        Text(ChatWords.marked(ChatWords.typed(words), needle)).fixedSize(horizontal: false, vertical: true)
    }
}

/// The rest of that message, which only the agent needs, folded as a note is (`ChatNoteLine`).
struct ChatTold: View {
    let words: String, model: ChatModel
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Button {
                model.unfolds { open.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                    Text("What Kelp told the agent")
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.ui(TextSize.row)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open {
                Text(verbatim: words).font(.ui(TextSize.row)).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, Metrics.inset)
            }
        }
        // As it shuts, its words would lie over the answer under the band.
        .clipShape(Rectangle().inset(by: -Metrics.gap))
    }
}
