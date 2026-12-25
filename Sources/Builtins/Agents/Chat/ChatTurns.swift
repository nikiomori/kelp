import Core
import DesignKit
import KelpKit
import SwiftUI

/// One turn of a chat: a prompt on its block, a run of tools as one line, or the agent's words.
struct TurnView: View, Equatable {
    let turn: ChatModel.Turn, model: ChatModel, code: NSColor
    /// What opens the page the agent works on now, when this is the turn it does so in.
    var page: String?
    /// Set on the words a finished answer ends with.
    var answer: ChatAnswer?
    /// What find looks for.
    var needle = ""
    /// Set on a message that can be asked another way: where the new chat starts.
    var place: ChatEdit.Place?
    @State private var pointed = false

    nonisolated static func == (left: TurnView, right: TurnView) -> Bool {
        left.turn == right.turn && left.code == right.code && left.page == right.page && left.answer == right.answer
            && left.needle == right.needle && left.place == right.place
    }

    var body: some View {
        let translation = model.translation(of: turn)
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if let thought = turn.thought { ChatThought(thought: thought, model: model) }
            switch turn.role {
            case .user:
                PromptBand(
                    text: turn.text, pictures: ChatPicture.all(turn.steps), needle: needle,
                    translated: translation?.blocks?.first?.texts.first, model: model
                )
                .opacity(translation?.slow == true ? InkShade.other.rawValue : 1)
                .id(ChatSpot(turn: turn.id, block: 0))
                .contextMenu { menu(ChatModel.blocks(turn), translation) }
                note(translation)
            case .did: RunOfTools(turn: turn, model: model, page: page)
            case .agent where turn.printed == .plain:
                ChatCode(text: turn.text, needle: needle, model: model).id(ChatSpot(turn: turn.id, block: 0))
            case .agent where turn.printed == .markdown:
                AnswerText(
                    turn: turn.id, blocks: ChatMarkdown.blocks(turn.text), code: Color(nsColor: code), needle: needle,
                    model: model
                )
                .padding(Metrics.inset)
                .background(
                    Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
            case .agent:
                let blocks = translation?.blocks ?? ChatMarkdown.blocks(turn.text)
                AnswerText(
                    turn: turn.id, blocks: blocks, code: Color(nsColor: code), needle: needle, model: model
                )
                .contextMenu { menu(blocks, translation) }
                .opacity(translation?.slow == true ? InkShade.other.rawValue : 1)
                note(translation)
                if let answer {
                    ChatActs(
                        text: words(translation), answer: answer, model: model,
                        translate: model.canTranslate(turn, blocks)
                            ? (translation != nil, { model.toggleTranslation(of: turn) }) : nil
                    )
                    .opacity(answer.last || pointed ? 1 : 0)
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { pointed = $0 }
        .overlay(alignment: .bottomTrailing) {
            // Its top at the message's foot. The guide is read off the outermost view, so not off the `if`'s.
            ZStack { if let place { ChatEditRow(turn: turn, place: place, model: model, pointed: pointed) } }
                .alignmentGuide(.bottom) { $0[.top] }
        }
    }
}

extension TurnView {
    /// What Copy takes: what is shown.
    private func words(_ translation: ChatTranslation?) -> String {
        translation?.blocks.map(ChatMarkdown.source)
            ?? (turn.role == .user ? PromptBand.split(turn.text).words : turn.text)
    }

    /// A right-click on the message.
    @ViewBuilder private func menu(
        _ blocks: [ChatMarkdown.Block], _ translation: ChatTranslation?
    ) -> some View {
        Button(answer == nil ? String(localized: "Copy") : String(localized: "Copy Answer")) {
            copyText(words(translation))
        }
        if model.canTranslate(turn, blocks) {
            Button(translation == nil ? String(localized: "Translate") : String(localized: "Show Original")) {
                model.toggleTranslation(of: turn)
            }
        }
    }

    @ViewBuilder private func note(_ translation: ChatTranslation?) -> some View {
        if let translation, translation.blocks != nil {
            ChatTranslationNote(translation: translation) { model.toggleTranslation(of: turn) }
        }
    }
}

/// The user's own message, on a block as wide as the column.
struct PromptBand: View {
    let text: String
    var pictures: [ChatPicture] = [], needle = ""
    /// Its words in another language, shown in their place.
    var translated: AttributedString?
    let model: ChatModel
    var body: some View {
        let (words, extras, comments) = Self.split(text)
        VStack(alignment: .leading, spacing: Metrics.gap) {
            if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            if !words.isEmpty {
                Text(ChatWords.marked(translated ?? ChatWords.typed(words), needle)).font(.ui(TextSize.reading))
                    .lineSpacing(Metrics.readingGap)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let extras {
                Label(ChatExtra.words(in: extras), systemImage: "paperclip")
                    .font(.ui(TextSize.row)).foregroundStyle(.secondary).lineLimit(1).help(extras)
            }
            if let comments {
                Label(String(localized: "With comments on the changes"), systemImage: "text.bubble")
                    .font(.ui(TextSize.row)).foregroundStyle(.secondary).help(comments)
            }
        }
        .padding(.horizontal, Metrics.chatGap).padding(.vertical, Metrics.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
    }

    /// The words typed, and what was sent with them, which the agent reads as pages of text: what words of the message
    /// stand for (`ChatExtra`), and the review comments (`CommentSend`).
    static func split(_ text: String) -> (words: String, extras: String?, comments: String?) {
        func cut(_ text: String, at heading: String) -> (String, String?) {
            guard let start = text.range(of: heading) else { return (text, nil) }
            let before = text[..<start.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return (before, String(text[start.lowerBound...]))
        }
        let (rest, comments) = cut(text, at: CommentSend.heading), (words, extras) = cut(rest, at: ChatExtra.heading)
        return (words, extras, comments)
    }
}

/// What the agent did between its words: one grey line that unfolds into every step, then the files it changed.
private struct RunOfTools: View {
    let turn: ChatModel.Turn, model: ChatModel, page: String?
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Button {
                model.holds = true
                withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) { open.toggle() }
            } label: {
                HStack(spacing: Metrics.gapWide) {
                    Image(systemName: ChatSteps.symbol(turn.steps)).font(.symbol(Metrics.iconSmall))
                        .frame(width: Metrics.iconSlot)
                    Text(verbatim: turn.text).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.ui(TextSize.body)).foregroundStyle(.secondary)
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if open { steps }
            let pictures = ChatPicture.all(turn.steps)
            if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            ChatMade(turn: turn, model: model, page: page)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            ForEach(Array((turn.steps ?? []).enumerated()), id: \.offset) { _, step in
                ChatStepRow(step: step, model: model)
            }
        }
        .padding(.leading, Metrics.inset)
    }
}

/// The pages and the files a run of tools made.
struct ChatMade: View {
    let turn: ChatModel.Turn, model: ChatModel, page: String?
    var body: some View {
        let files = ChatPages.files(of: turn) { model.fullPath($0) }
        if !files.isEmpty || turn.pages?.isEmpty == false {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                if let pages = turn.pages, !pages.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(pages, id: \.item.target) {
                            ChatPageRow(page: $0, now: $0.item.target == page, model: model)
                        }
                    }
                }
                if !files.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(files, id: \.path) { ChatFileRow(file: $0, turn: turn, model: model) }
                    }
                    .padding(.horizontal, Metrics.chatGap).padding(.vertical, Metrics.gap)
                    .background(
                        Color(nsColor: .fillRest),
                        in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
                }
            }
        }
    }
}

/// The agent's words, block by block.
/// Limit: text is selected one block at a time; Copy Answer takes all of it.
struct AnswerText: View {
    let turn: String, blocks: [ChatMarkdown.Block], code: Color, needle: String, model: ChatModel
    /// Each block fades in as it comes.
    var fades = false
    /// The files the words name, looked up after they are shown.
    @State private var files: [String: URL] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(block).modifier(FadesIn(on: fades)).id(ChatSpot(turn: turn, block: index))
            }
        }
        .textSelection(.enabled)
        .task(id: blocks) { files = await model.files(blocks) }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(_ block: ChatMarkdown.Block) -> some View {
        switch block {
        case .text(let text, let heading):
            words(text, heading.map { $0 < 3 ? TextSize.heading : TextSize.reading }, bold: heading != nil)
        case .item(let text, let mark, let depth):
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
                Text(verbatim: mark ?? "").font(.ui(TextSize.reading).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(minWidth: Metrics.appIcon, alignment: .trailing)
                words(text)
            }
            .padding(.leading, CGFloat(depth - 1) * Metrics.pageInset)
        case .quote(let text):
            words(text).foregroundStyle(.secondary).padding(.leading, Metrics.inset)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: Metrics.strokeBold)
                }
        case .code(let text, let language): ChatCode(text: text, language: language, needle: needle, model: model)
        case .rule: Divider()
        case .table(let rows): table(rows)
        }
    }

    private func words(_ text: AttributedString, _ size: CGFloat? = nil, bold: Bool = false) -> some View {
        var text = ChatWords.linked(text, files)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            if run.link == nil { text[run.range].foregroundColor = code }
            text[run.range].font = .uiMono(TextSize.row)
        }
        return Text(ChatWords.marked(text, needle)).font(
            .ui(size ?? TextSize.reading, weight: bold ? .semibold : .regular)
        )
        .lineSpacing(Metrics.readingGap).fixedSize(horizontal: false, vertical: true)
    }

    /// Its columns are as wide as their words; a table wider than the chat scrolls.
    private func table(_ rows: [[AttributedString]]) -> some View {
        ViewThatFits(in: .horizontal) {
            grid(rows)
            ScrollView(.horizontal, showsIndicators: false) { grid(rows) }
        }
        .padding(.vertical, Metrics.gap)
    }

    private func grid(_ rows: [[AttributedString]]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: Metrics.pageInset, verticalSpacing: Metrics.gapWide) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        // A date or a name broken in two is hard to read; a sentence takes more lines.
                        let short = cell.characters.count <= 24
                        words(cell, bold: index == 0)
                            .frame(
                                idealWidth: short ? nil : Metrics.popoverWidth, maxWidth: short ? nil : .infinity,
                                alignment: .leading
                            )
                            .fixedSize(horizontal: short, vertical: true)
                    }
                }
                if index < rows.count - 1 {   // the one under the head is stronger
                    Divider().overlay(index == 0 ? Color(nsColor: .tertiaryLabelColor) : .clear)
                        .gridCellUnsizedAxes(.horizontal)
                }
            }
        }
    }
}
