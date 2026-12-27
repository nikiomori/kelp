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
    /// Where a text's button stands, left of it. Pointing there is pointing at the text.
    private static let margin = Metrics.control + Metrics.gapTight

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
            case .did where turn.note != nil: if let note = turn.note { ChatNoteLine(note: note, model: model) }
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
                .onAppear { model.shows(turn, true) }
                .onDisappear { model.shows(turn, false) }
                if !model.translates { note(translation) }   // or it would be under every text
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
        .overlay(alignment: .topLeading) {
            if pointed, turn.role == .agent, turn.printed == nil, model.canTranslate(turn, ChatModel.blocks(turn)) {
                Button {
                    model.toggleTranslation(of: turn)
                } label: {
                    Image(systemName: "translate")
                }
                .buttonStyle(IconButtonStyle(String(localized: "Translate"), size: .row, isOn: translation != nil))
                .offset(x: -Self.margin)
            }
        }
        .padding(.leading, Self.margin).contentShape(Rectangle()).onHover { pointed = $0 }
        .padding(.leading, -Self.margin)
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
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let (words, extras, comments) = Self.split(text)
        let pages = extras.map(ChatWebPage.all) ?? []
        VStack(alignment: .leading, spacing: Metrics.inset) {
            band(words, extras, comments, pages)
            ForEach(pages, id: \.address) { ChatPageLine(page: $0, model: model) }
        }
    }

    private func band(_ words: String, _ extras: String?, _ comments: String?, _ pages: [ChatWebPage]) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            if !words.isEmpty {
                ChatPageChip.text(
                    ChatWords.marked(translated ?? ChatWords.typed(words), needle), pages, dark: scheme == .dark
                )
                .font(.ui(TextSize.reading)).lineSpacing(Metrics.readingGap)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .reads(as: translated.map { String($0.characters) } ?? words)
            }
            if let extras, case let rest = ChatExtra.words(in: extras, but: pages), !rest.isEmpty {
                Label(rest, systemImage: "paperclip")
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

/// What the agent did between its words: one grey line that unfolds into every step, then the files it changed. Agents
/// it started have their rows instead.
private struct RunOfTools: View {
    let turn: ChatModel.Turn, model: ChatModel, page: String?
    @State private var open = false

    var body: some View {
        let helpers = (turn.steps ?? []).flatMap { $0.helpers ?? [] }
        VStack(alignment: .leading, spacing: Metrics.gap) {
            if helpers.isEmpty { line } else { ChatAgents(helpers: helpers, model: model) }
            if open { steps }
            let pictures = ChatPicture.all(turn.steps)
            if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            ChatMade(turn: turn, model: model, page: page)
        }
    }

    private var line: some View {
        Button {
            model.holds = true
            withAnimation(.easeOut(duration: Motion.duration(Motion.fast))) { open.toggle() }
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Image(systemName: ChatSteps.symbol(turn.steps)).font(.symbol(Metrics.iconSmall))
                    .frame(width: Metrics.iconSlot)
                Text(verbatim: model.line(of: turn)).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .font(.ui(TextSize.body)).foregroundStyle(.secondary)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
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
struct AnswerText: View {
    let turn: String, blocks: [ChatMarkdown.Block], code: Color, needle: String, model: ChatModel
    /// Each block fades in as it comes.
    var fades = false
    /// The files the words name, looked up after they are shown.
    @State private var files: [String: URL] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                ChatBlock(block: block, files: files, code: code, needle: needle, model: model)
                    .modifier(FadesIn(on: fades)).id(ChatSpot(turn: turn, block: index))
            }
        }
        .textSelection(.enabled)
        .background { ChatSelection(blocks: blocks, pictures: Set(files.filter { ChatBlock.isPicture($1) }.keys)) }
        .task(id: blocks) { files = await model.files(blocks) }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
