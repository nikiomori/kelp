import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Where the user's messages stand in the page, by turn: over its top edge, at it, or below.
struct ChatPlaces: Equatable {
    enum Place { case above, at, below }
    var places: [String: Place] = [:]

    static func place(_ top: CGFloat) -> Place {
        top < -Metrics.gapWide ? .above : top > Metrics.gapWide ? .below : .at
    }

    /// The message whose answer is read now: the last at the page's top or over it, and at the chat's end its last.
    func now(_ prompts: [String], atEnd: Bool) -> String? {
        atEnd ? prompts.last : prompts.last { (places[$0] ?? .below) != .below } ?? prompts.first
    }

    /// The message to go to from here: back to the start of what is read, then the one before; or on to the next. nil
    /// past the last, which is the chat's end.
    func next(_ prompts: [String], by step: Int) -> String? {
        step < 0 ? prompts.last { places[$0] == .above } ?? prompts.first : prompts.first { places[$0] == .below }
    }
}

/// A mark for each of the user's messages at the chat's edge. Pointing at one reads it, a click goes there.
struct ChatMarks: View {
    let prompts: [ChatModel.Turn], turns: [ChatModel.Turn], now: String?
    let go: (String) -> Void
    @State private var pointed: String?
    /// The most messages a chat has without marks.
    static let few = 3

    var body: some View {
        GeometryReader { pane in
            let step = min(Metrics.chatMarkStep, pane.size.height / CGFloat(prompts.count))
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(Array(prompts.enumerated()), id: \.element.id) { index, prompt in
                    mark(prompt, step)
                        .overlay(
                            alignment: CGFloat(index) * step < pane.size.height / 2 ? .topTrailing : .bottomTrailing
                        ) {
                            if pointed == prompt.id {
                                ChatMarkCard(said: .init(prompt, in: turns)).padding(.trailing, Metrics.chatInset * 2)
                                    .allowsHitTesting(false).transition(.opacity)
                            }
                        }
                        .zIndex(pointed == prompt.id ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: pointed)
        .animation(.easeOut(duration: Motion.duration(Motion.fast)), value: now)
    }

    private func mark(_ prompt: ChatModel.Turn, _ step: CGFloat) -> some View {
        let lit = prompt.id == now || prompt.id == pointed
        return Button {
            go(prompt.id)
        } label: {
            Capsule().fill(Color(nsColor: lit ? .labelColor : .tertiaryLabelColor))
                .frame(width: lit ? Metrics.chatMarkNow : Metrics.chatMark.width, height: Metrics.chatMark.height)
                .frame(width: Metrics.chatMarkNow, height: step, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { pointed = prompt.id } else if pointed == prompt.id { pointed = nil }
        }
        .accessibilityLabel(PromptBand.split(prompt.text).words)
        .accessibilityAddTraits(prompt.id == now ? .isSelected : [])
    }
}

/// A message, the start of its answer, and how many files its turn changed.
struct ChatMarkCard: View {
    struct Said: Equatable {
        var asked: String, answered: String
        init(_ prompt: ChatModel.Turn, in turns: [ChatModel.Turn]) {
            asked = PromptBand.split(prompt.text).words
            let after = turns.drop { $0.id != prompt.id }.dropFirst().prefix { $0.role != .user }
            let answer = after.last { $0.role == .agent && $0.printed == nil }?.text ?? ""
            let files = Set(after.flatMap { $0.files ?? [] }.map(\.path)).count
            answered = [Self.sentence(answer), files > 0 ? String(localized: "\(files) files changed.") : ""]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }

        /// The first sentence of an answer's first words.
        private static func sentence(_ answer: String) -> String {
            let words = ChatMarkdown.blocks(answer).lazy.flatMap(\.texts).map { String($0.characters) }.first ?? ""
            var first = ""
            words.enumerateSubstrings(in: words.startIndex..., options: .bySentences) { sentence, _, _, stop in
                first = sentence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                stop = true
            }
            return first
        }
    }
    let said: Said

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            if !said.asked.isEmpty { Text(verbatim: said.asked).fontWeight(.medium).lineLimit(2) }
            if !said.answered.isEmpty { Text(verbatim: said.answered).foregroundStyle(.secondary).lineLimit(3) }
        }
        .font(.ui(TextSize.row)).multilineTextAlignment(.leading)
        .frame(width: Metrics.cardWidth - 2 * Metrics.inset, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
        .floatingCard()
    }
}
