import Core
import DesignKit
import KelpKit
import SwiftUI

extension ChatModel {
    /// What the agent thinks, or has just thought and its conversation doesn't have yet.
    var thinking: ConversationEvent.Thinking? {
        guard working, let thinking = app.latest(ConversationEvent.self, id)?.thinking else { return nil }
        guard thinking.seconds != nil else { return thinking }
        // Only in the turn it is of: it may have thought the same before.
        let now = turns.reversed().prefix { $0.role != .user || $0.amid == true }
        return now.contains { $0.thought?.text.contains(thinking.text) == true } ? nil : thinking
    }
    /// The same while it still comes: what it runs meanwhile says more.
    var thinksNow: ConversationEvent.Thinking? {
        guard running == nil, let thinking, thinking.seconds == nil else { return nil }
        return thinking
    }

    /// A thought that still comes, as far as it is translated.
    func told(thought text: String) -> String {
        told([.text(AttributedString(text), heading: nil)], open: true).first?.texts.first.map { String($0.characters) }
            ?? ""
    }
}

extension ChatThought {
    /// One that is over, until the conversation has it.
    init(_ over: ConversationEvent.Thinking, _ model: ChatModel) {
        self.init(thought: .init(text: over.text, seconds: over.seconds ?? 0), model: model)
    }
}

/// A thought while it comes: its last three lines, and all of it after a click.
struct ChatThinking: View {
    let text: String, model: ChatModel
    @State private var open = false

    /// The lines it ends with, whole, so that they break where they broke before as more comes, and without the empty
    /// ones between them. Twice as many as show: in translation the last of them come later.
    static func end(of text: String) -> String {
        text.split(separator: "\n").suffix(2 * rows).joined(separator: "\n")
    }
    private static let rows = 3
    private static var height: CGFloat {
        let font = NSFont.chat(TextSize.row)
        return CGFloat(rows) * (font.ascender - font.descender + font.leading).rounded(.up)
    }

    var body: some View {
        let text = open ? text : Self.end(of: text)
        Button {
            model.unfolds { open.toggle() }
        } label: {
            // Not `.secondary`: on the window's glass that grey is mixed with what is under it, and shows none here,
            // where the text is cut.
            Text(verbatim: model.told(thought: text)).font(.chat(TextSize.row))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: open ? nil : Self.height, alignment: .bottomLeading)
                .clipped()
                .overlay(alignment: .top) { if !open { fade } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .onChange(of: text, initial: true) {
            model.thoughtInSight = $1
            model.translateAll()
        }
        .onDisappear { model.thoughtInSight = nil }
    }

    /// Over the first of the lines once there are more: a cover and no mask, for the reason `FadesIn` gives.
    private var fade: some View {
        GeometryReader { place in
            let ground = Color(nsColor: model.app.themes.terminalBackground)
            if place.size.height >= Self.height {
                LinearGradient(colors: [ground, ground.opacity(0)], startPoint: .top, endPoint: .center)
            }
        }
        .allowsHitTesting(false)
    }
}
