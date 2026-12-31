import Core
import DesignKit
import KelpKit
import SwiftUI

/// One turn of a chat: a prompt on its block, a run of tools as one line, or the agent's words.
struct TurnView: View, Equatable {
    let turn: ChatModel.Turn, model: ChatModel, code: NSColor
    /// What opens the page the agent works on now, when this is the turn it does so in.
    var page: String?
    /// The agent still writes in it: Crush keeps its words in the conversation as they come.
    var isOpen = false
    /// Set on the words a finished answer ends with.
    var answer: ChatAnswer?
    /// What find looks for.
    var needle = ""
    /// Set on a message that can be asked another way: where the new chat starts.
    var place: ChatEdit.Place?
    /// Its run of tools is of a piece of work, which has its files and pages (`ChatPartView`).
    var isWork = false
    @State private var pointed = false
    /// Where a text's button stands, left of it. Pointing there is pointing at the text.
    private static let margin = Metrics.control + Metrics.gapTight

    nonisolated static func == (left: TurnView, right: TurnView) -> Bool {
        left.turn == right.turn && left.code == right.code && left.page == right.page && left.answer == right.answer
            && left.needle == right.needle && left.place == right.place && left.isWork == right.isWork
            && left.isOpen == right.isOpen
    }

    var body: some View {
        let translation = model.translation(of: turn)
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            if let thought = turn.thought { ChatThought(thought: thought, model: model).padding(.horizontal, inset) }
            switch turn.role {
            case .user:
                PromptBand(
                    text: turn.text, pictures: ChatPicture.all(turn.steps), needle: needle,
                    translated: translation?.blocks?.first?.texts.first,
                    edit: place.map { ChatEditRow(turn: turn, place: $0, model: model, pointed: pointed) }, model: model
                )
                .opacity(translation?.slow == true ? InkShade.other.rawValue : 1)
                .id(ChatSpot(turn: turn.id, block: 0))
                .contextMenu { menu(ChatModel.blocks(turn), translation) }
                note(translation).padding(.horizontal, inset)
            case .did where turn.note != nil:
                if let note = turn.note { ChatNoteLine(note: note, model: model).padding(.horizontal, inset) }
            case .did: RunOfTools(turn: turn, model: model, page: page, isWork: isWork)
            case .agent where turn.printed == .plain:
                ChatCode(text: turn.text, needle: needle, model: model).id(ChatSpot(turn: turn.id, block: 0))
                    .padding(.horizontal, inset)
            case .agent where turn.printed == .markdown:
                AnswerText(
                    turn: turn.id, blocks: ChatMarkdown.blocks(turn.text), code: Color(nsColor: code), needle: needle,
                    model: model
                )
                .padding(.horizontal, inset).padding(.vertical, Metrics.inset)
                .background(
                    Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
            case .agent:
                let blocks = translation?.blocks ?? ChatMarkdown.blocks(turn.text, open: isOpen || turn.over == false)
                let menu = menu(blocks, translation)
                VStack(alignment: .leading, spacing: Metrics.gapWide) {
                    AnswerText(
                        turn: turn.id, blocks: blocks, code: Color(nsColor: code), needle: needle, model: model,
                        isWritten: isOpen || turn.over == false
                    )
                    .opacity(translation?.slow == true ? InkShade.other.rawValue : 1)
                    .onAppear { model.shows(turn, true) }
                    .onDisappear { model.shows(turn, false) }
                    .padding(.horizontal, inset)
                    // Else it would be under every text.
                    if !model.translates { note(translation).padding(.horizontal, inset) }
                    if let answer {
                        ChatActs(
                            text: words(translation), answer: answer, model: model,
                            translate: model.canTranslate(turn, blocks)
                                ? (translation != nil, { model.toggleTranslation(of: turn) }) : nil
                        )
                        .opacity(answer.last || pointed ? 1 : 0)
                        .padding(.horizontal, inset)
                    }
                }
                // Between its words and beside them too.
                .contentShape(Rectangle()).contextMenu { menu }.environment(\.messageMenu, AnyView(menu))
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
                .offset(x: inset - Self.margin)
            }
        }
        .padding(.leading, Self.margin - inset).contentShape(Rectangle()).onHover { pointed = $0 }
        .padding(.leading, inset - Self.margin)
    }
    /// All words start at one edge; what has a ground stands out past it by this much.
    private var inset: CGFloat { Metrics.chatGap }
}

extension TurnView {
    /// What Copy takes: what is shown.
    private func words(_ translation: ChatTranslation?) -> String {
        translation?.blocks.map(ChatMarkdown.source)
            ?? (turn.role == .user ? turn.words : turn.text)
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
        // What shows only while the message is pointed at has to be reached without pointing too.
        if let answer {
            ForEach(model.ways(from: answer), id: \.title) { way in Button(way.title) { Task { await way.go() } } }
        }
        if let place { Button(ChatEdit.title) { Task { await model.edit(turn, at: place) } } }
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
    /// Set on one that can be asked another way.
    var edit: ChatEditRow?
    let model: ChatModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let (words, told, extras, comments) = Self.split(text, pictures)
        let pages = extras.map(ChatWebPage.all) ?? []
        VStack(alignment: .leading, spacing: Metrics.inset) {
            band(words, told, extras, comments, pages)
            ForEach(pages, id: \.address) {
                ChatPageLine(page: $0, model: model).padding(.horizontal, Metrics.chatGap)
            }
        }
    }

    private func band(
        _ words: String, _ told: String?, _ extras: String?, _ comments: String?, _ pages: [ChatWebPage]
    ) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            let pictures = ChatPicture.split(text, pictures).pictures
            if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            let (documents, words) = sentFiles(in: words)
            if !documents.isEmpty {
                PictureRows { ForEach(documents, id: \.self) { ChatFileTile(path: $0, row: documents, model: model) } }
            }
            if let brief = told == nil || translated != nil ? nil : TaskBrief(words) {
                ChatTask(brief: brief, needle: needle)
            } else if !words.isEmpty {
                let shown = translated.map { String($0.characters) } ?? words
                ChatPageChip.text(
                    ChatWords.marked(translated ?? ChatWords.typed(words), needle), pages, dark: scheme == .dark
                )
                .font(.chat(TextSize.reading)).lineSpacing(Metrics.readingGap)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .reads(as: shown)
                // VoiceOver can go from one message of the user's to the next, as ⌥↑ and ⌥↓ do.
                .accessibilityLabel([String(localized: "You"), shown].joined(separator: ": "))
                .accessibilityAddTraits(.isHeader)
            }
            if let told { ChatTold(words: TaskBrief.told(told), model: model) }
            if let extras, case let rest = ChatExtra.words(in: extras, but: pages), !rest.isEmpty {
                Label(rest, systemImage: "paperclip")
                    .font(.chat(TextSize.row)).foregroundStyle(.secondary).lineLimit(1).help(extras)
            }
            if let comments {
                Label(String(localized: "With comments on the changes"), systemImage: "text.bubble")
                    .font(.chat(TextSize.row)).foregroundStyle(.secondary).help(comments)
            }
        }
        .padding(.horizontal, Metrics.chatGap).padding(.vertical, Metrics.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .fillRest), in: RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
        )
        .overlay(alignment: .bottomTrailing) { edit }
    }

    /// The documents sent with the words, which stand as tiles over them. A host's aren't here to draw.
    /// Limit: words in another language keep the paths, which were translated with them, and have no tiles.
    private func sentFiles(in words: String) -> (files: [String], words: String) {
        guard translated == nil, model.host == nil else { return ([], words) }
        return ChatDraft.documents(in: words)
    }

    /// The words typed, without what names a picture sent with them, and what else was sent, which the agent reads as
    /// pages of text: how Kelp wants a task done (`TaskBrief`), what words of the message stand for (`ChatExtra`), and
    /// the review comments (`CommentSend`).
    static func split(
        _ text: String, _ pictures: [ChatPicture] = []
    ) -> (words: String, told: String?, extras: String?, comments: String?) {
        func cut(_ text: String, at heading: String) -> (String, String?) {
            guard let start = text.range(of: heading) else { return (text, nil) }
            let before = text[..<start.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return (before, String(text[start.lowerBound...]))
        }
        let (rest, comments) = cut(ChatPicture.split(text, pictures).words, at: CommentSend.heading)
        let (all, extras) = cut(rest, at: ChatExtra.heading)
        let (words, told) = TaskBrief.parts(all)
        return (words, told, extras, comments)
    }
}

extension SessionConversation.Turn {
    /// The words of the user's message, as the chat shows them.
    var words: String { PromptBand.split(text, ChatPicture.all(steps)).words }
}

/// What the agent did between its words: one grey line that unfolds into every step, then the files it changed, unless
/// those stand with its piece of work. Agents it started have their rows instead.
private struct RunOfTools: View {
    let turn: ChatModel.Turn, model: ChatModel, page: String?, isWork: Bool
    @State private var open = false

    var body: some View {
        let helpers = (turn.steps ?? []).flatMap { $0.helpers ?? [] }
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Group {
                if helpers.isEmpty { line } else { ChatAgents(helpers: helpers, model: model) }
                if open { steps }
                let pictures = ChatPicture.all(turn.steps)
                if !pictures.isEmpty { ChatPictures(pictures: pictures, model: model) }
            }
            .padding(.horizontal, Metrics.chatGap)
            if !isWork { ChatMade(turn: turn, model: model, page: page) }
        }
    }

    private var line: some View {
        Button {
            model.unfolds { open.toggle() }
        } label: {
            HStack(spacing: Metrics.gap) {
                Text(verbatim: model.line(of: turn))
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .font(.chat(TextSize.row)).foregroundStyle(.secondary)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array((turn.steps ?? []).enumerated()), id: \.offset) { _, step in
                ChatStepRow(step: step, model: model)
            }
        }
        .padding(.leading, Metrics.inset)
    }
}

/// The agent's words, block by block.
struct AnswerText: View {
    let turn: String, blocks: [ChatMarkdown.Block], code: Color, needle: String, model: ChatModel
    /// Each block fades in as it comes, over this colour, which the words stand on.
    var fadesOver: NSColor?
    /// More of it may come: its last block isn't whole yet.
    var isWritten = false
    @Environment(\.colorScheme) private var scheme
    /// The files the words name, looked up after they are shown.
    @State private var files: [String: URL] = [:]

    var body: some View {
        let pictures = ChatBlock.pictures(blocks, files)
        let look = ChatDrawings.look(on: fadesOver ?? model.app.themes.terminalBackground, dark: scheme == .dark)
        let drawings = model.app.part { ChatDrawings() }
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                ChatBlock(block: block, files: files, code: code, needle: needle, model: model, pictures: pictures)
                    .modifier(FadesIn(over: fadesOver)).id(ChatSpot(turn: turn, block: index))
                    .environment(\.isStillWritten, isWritten && index == blocks.count - 1)
            }
        }
        .textSelection(.enabled).environment(\.drawings, drawings).environment(\.drawnLook, look)
        .background {
            let shown = files.filter { ChatBlock.isPicture($1) }.keys
            ChatSelection(
                blocks: blocks, pictures: drawings.sources(blocks, look, needle, isWritten).union(shown))
        }
        .task(id: blocks) {
            let found = await model.files(blocks)
            if !Task.isCancelled { files = found }   // more was said meanwhile, and is looked up
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
