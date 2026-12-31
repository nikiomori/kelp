import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// Where a chat's words stand in a pane. What was done for them stands at their right where there is room; the words
/// keep the middle of the pane as long as they can, and then move left for it.
@MainActor struct ChatPlacing: Equatable {
    /// The least pane with room beside the words.
    static let wide = Metrics.chatInset + ChatView.column + beside + Metrics.chatWorkEdge.lowerBound
    private static let beside = Metrics.chatWorkGap + Metrics.chatWork
    let lead: CGFloat, column: CGFloat, isWide: Bool

    init(_ pane: CGFloat) {
        isWide = pane >= Self.wide
        column = max(0, min(ChatView.column, pane - 2 * Metrics.chatInset))
        let middle = (pane - column) / 2, room = pane - column - Self.beside - Metrics.chatWorkEdge.upperBound
        lead = isWide ? max(Metrics.chatInset, min(middle, room)) : middle
    }
}

extension View {
    /// As wide as the chat's words, where they stand.
    func inColumn(of place: ChatPlacing, _ alignment: Alignment = .leading) -> some View {
        frame(width: place.column, alignment: alignment).padding(.leading, place.lead)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The files of a piece of work whose changes show, and which of its lists are open.
@MainActor @Observable
final class ChatOpened {
    /// What changed in each, by its path.
    var changes: [String: [Hunk]] = [:]
    /// The files are listed under the line of work, and all of them beside the words.
    var lists = false
    var all = false
    @ObservationIgnored private var reading: Set<String> = []

    /// A click unfolds what changed in a file; with ⌘ it opens beside the chat, where it can be undone.
    func click(_ file: SessionTurn.Turn.File, of turn: ChatModel.Turn, _ model: ChatModel) {
        let beside = NSEvent.modifierFlags.contains(.command)
        Task { await show(file, of: turn, model, beside: beside) }
    }

    func show(_ file: SessionTurn.Turn.File, of turn: ChatModel.Turn, _ model: ChatModel, beside: Bool = false) async {
        if beside { return await model.open(file, of: turn) }
        guard reading.insert(file.path).inserted else { return }
        defer { reading.remove(file.path) }
        let opens = changes[file.path] == nil
        let shown = opens ? await model.changes(in: file, of: turn) : nil
        // A picture, a file too big to send, a turn Kelp kept no copy of: beside the chat it says which.
        if opens, shown == nil { return await model.open(file, of: turn) }
        model.unfolds { changes[file.path] = shown }
    }

    /// The agent changed a file again in the same turn.
    func follow(
        _ before: [SessionTurn.Turn.File], _ files: [SessionTurn.Turn.File], of turn: ChatModel.Turn, _ model: ChatModel
    ) async {
        for file in files where changes[file.path] != nil && !before.contains(file) {
            changes[file.path] = await model.changes(in: file, of: turn)
        }
    }
}

/// A message and what follows it, with the work beside it in a wide pane, else on a line under the message.
struct ChatPartView<Words: View>: View {
    let part: ChatPart, model: ChatModel, code: NSColor, place: ChatPlacing
    /// What opens the page the agent works on now, when it does so for this message.
    var page: String?
    /// Its message is being changed: all that follows it leaves the chat.
    var leaves = false
    /// Draws a turn.
    @ViewBuilder let words: (ChatModel.Turn) -> Words
    private var opened: ChatOpened { model.opened(part.id) }

    var body: some View {
        let fold = part.fold, made = fold.map { ChatWorkMade($0, model) }
        let ink = leaves ? InkShade.other.rawValue : 1
        HStack(alignment: .top, spacing: Metrics.chatWorkGap) {
            VStack(alignment: .leading, spacing: Metrics.chatGap) {
                ForEach(part.order(inLine: !place.isWide).map { part.items[$0] }, id: \.inPart) { item in
                    switch item {
                    case .turn(let turn) where turn.role == .user: words(turn)
                    case .turn(let turn): words(turn).opacity(ink)
                    case .fold(let fold):
                        if let made { inside(fold, made).opacity(ink) }
                    }
                }
            }
            .frame(width: place.column, alignment: .leading)
            if place.isWide, let fold, let made {
                ChatWorkSide(fold: fold, made: made, model: model, opened: opened, page: page)
                    .frame(width: Metrics.chatWork, alignment: .leading)
                    .padding(.top, Metrics.inset - Metrics.lineGap)   // its first line level with the message's
                    .opacity(ink)
            }
        }
        .onChange(of: made?.files ?? []) { before, files in
            guard let made else { return }
            Task { await opened.follow(before, files, of: made.turn, model) }
        }
    }

    /// What of the work is between the message and the answer.
    @ViewBuilder private func inside(_ fold: ChatFold, _ made: ChatWorkMade) -> some View {
        if !place.isWide { ChatWorkLine(fold: fold, made: made, model: model, opened: opened, page: page) }
        ForEach(fold.plans.indices, id: \.self) {
            ChatPlanDone(steps: fold.plans[$0].flatMap(\.items), model: model).padding(.horizontal, Metrics.chatGap)
        }
        if !fold.isOpen {
            if model.unfolded.contains(fold.id) {
                ForEach(fold.work) {
                    TurnView(turn: $0, model: model, code: code, needle: model.found.needle, isWork: true).equatable()
                        .id($0.id)
                }
                .foregroundStyle(.secondary)
            } else if !fold.helpers.isEmpty {
                ChatAgents(helpers: fold.helpers, model: model, folded: true).padding(.horizontal, Metrics.chatGap)
            }
        }
        ForEach(made.drawn, id: \.item.target) {
            ChatPageCard(page: $0, model: model).padding(.horizontal, Metrics.chatGap)
        }
        if place.isWide {
            ForEach(made.files.filter { opened.changes[$0.path] != nil }, id: \.path) { file in
                VStack(alignment: .leading, spacing: Metrics.gapTight) {
                    Button {
                        opened.click(file, of: made.turn, model)
                    } label: {
                        HStack(spacing: Metrics.gapWide) {
                            ChatFileName(path: file.path, model: model)
                            Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                                .rotationEffect(.degrees(90))
                        }
                    }
                    .buttonStyle(PointerButtonStyle(flush: true)).padding(.horizontal, Metrics.chatGap)
                    .accessibilityValue(String(localized: "Expanded"))
                    if let hunks = opened.changes[file.path] { ChatDiff(lines: ChatDiff.lines(hunks), path: file.path) }
                }
                .font(.chat(TextSize.row)).foregroundStyle(.secondary)
            }
        }
    }
}

/// What a piece of work made: its files and pages, as those of one turn.
struct ChatWorkMade: Equatable {
    let turn: ChatModel.Turn, files: [SessionTurn.Turn.File]
    /// The pages that are a line, and those that are drawn (`ChatPageCard`).
    let pages: [SessionConversation.Page], drawn: [SessionConversation.Page]
    @MainActor init(_ fold: ChatFold, _ model: ChatModel) { self.init(fold.made, of: fold.work, model) }
    @MainActor init(_ turn: ChatModel.Turn, _ model: ChatModel) { self.init(turn, of: [turn], model) }
    @MainActor private init(_ turn: ChatModel.Turn, of work: [ChatModel.Turn], _ model: ChatModel) {
        self.turn = turn
        files = ChatPages.files(of: turn) { model.fullPath($0) }
        let all = turn.pages ?? [], here = Set(work.map(\.id))
        let places = all.isEmpty ? [] : [model.drawnPages.compactMapValues(\.run), model.leftPages]
        let isDrawn = { (page: SessionConversation.Page) in
            places.contains { $0[page.item.target].map(here.contains) == true }
        }
        pages = all.filter { !isDrawn($0) }
        drawn = all.filter(isDrawn)
    }
}

/// How long the work took, or what it did so far, and how much of it failed. A click opens it over the answer.
private struct ChatWorkTitle: View {
    let fold: ChatFold, model: ChatModel

    var body: some View {
        let open = model.unfolded.contains(fold.id)
        Button {
            model.holds = true
            if open { model.unfolded.remove(fold.id) } else { model.unfolded.insert(fold.id) }
        } label: {
            HStack(spacing: Metrics.gap) {
                if let seconds = fold.seconds {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: fold.title)
                        Text(verbatim: ChatAnswer.took(seconds)).lineLimit(1)
                    }
                } else {
                    Text(verbatim: fold.title)
                }
                if fold.failed > 0 { Text("\(fold.failed) failed").foregroundStyle(Color.textRed).fixedSize() }
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).rotationEffect(
                    .degrees(open ? 90 : 0))
            }
            .monospacedDigit()
        }
        .buttonStyle(PointerButtonStyle(flush: true)).help(fold.words)
        .accessibilityValue(open ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }
}

/// The work beside the words: how long it took, the pages, and the files.
private struct ChatWorkSide: View {
    let fold: ChatFold, made: ChatWorkMade, model: ChatModel, opened: ChatOpened, page: String?
    /// The most files listed before "4 more files".
    private static let few = 5

    var body: some View {
        let more = opened.all ? 0 : made.files.count - Self.few
        VStack(alignment: .leading, spacing: 0) {
            ChatWorkTitle(fold: fold, model: model).padding(.bottom, Metrics.lineGap)
            ForEach(made.pages, id: \.item.target) { ChatPageRow(page: $0, now: $0.item.target == page, model: model) }
            if !made.files.isEmpty, model.isPutBack(fold) {
                HStack(spacing: Metrics.gap) { ChatFilesCount(files: made.files, isBack: true) }.monospacedDigit()
                    .padding(.vertical, Metrics.lineGap)
            }
            ForEach(more > 0 ? Array(made.files.prefix(Self.few)) : made.files, id: \.path) { file in
                ChatFileRow(file: file, isOpen: opened.changes[file.path] != nil, isMarked: true, model: model) {
                    opened.click(file, of: made.turn, model)
                }
            }
            if more > 0 {
                Button {
                    model.holds = true
                    opened.all = true
                } label: {
                    HStack(spacing: Metrics.gap) {
                        Text("\(more) more files")
                        Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                    }
                }
                .buttonStyle(PointerButtonStyle(flush: true))
            }
        }
        .font(.chat(TextSize.row)).foregroundStyle(.secondary)
    }
}

/// The work on one line, where there is no room beside the words: its files are a click away.
private struct ChatWorkLine: View {
    let fold: ChatFold, made: ChatWorkMade, model: ChatModel, opened: ChatOpened, page: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gapTight) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.pageTop) {
                    ChatWorkTitle(fold: fold, model: model)
                    Spacer(minLength: 0)
                    count
                }
                VStack(alignment: .leading, spacing: 0) {
                    ChatWorkTitle(fold: fold, model: model)
                    count
                }
            }
            .padding(.horizontal, Metrics.chatGap)
            if !made.pages.isEmpty {
                VStack(spacing: 0) {
                    ForEach(made.pages, id: \.item.target) {
                        ChatPageRow(page: $0, now: $0.item.target == page, model: model)
                    }
                }
                .padding(.horizontal, Metrics.chatGap)
            }
            if opened.lists { ChatFileList(files: made.files, turn: made.turn, model: model, opened: opened) }
        }
        .font(.chat(TextSize.row)).foregroundStyle(.secondary)
    }

    @ViewBuilder private var count: some View {
        if !made.files.isEmpty {
            Button {
                model.unfolds { opened.lists.toggle() }
            } label: {
                HStack(spacing: Metrics.gap) {
                    ChatFilesCount(files: made.files, isBack: model.isPutBack(fold))
                    Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny))
                        .rotationEffect(.degrees(opened.lists ? 90 : 0))
                }
                .monospacedDigit().fixedSize()
            }
            .buttonStyle(PointerButtonStyle(flush: true))
            .accessibilityValue(opened.lists ? String(localized: "Expanded") : String(localized: "Collapsed"))
        }
    }
}

/// Changed files one under another, each with its change under it while that shows.
private struct ChatFileList: View {
    let files: [SessionTurn.Turn.File], turn: ChatModel.Turn, model: ChatModel, opened: ChatOpened

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(files, id: \.path) { file in
                let hunks = opened.changes[file.path]
                ChatFileRow(file: file, isOpen: hunks != nil, model: model) { opened.click(file, of: turn, model) }
                    .padding(.horizontal, Metrics.chatGap)
                if let hunks {
                    ChatDiff(lines: ChatDiff.lines(hunks), path: file.path).padding(.top, Metrics.lineGap)
                        .padding(.bottom, Metrics.chatGap)
                }
            }
        }
    }
}

/// The pages and the files of a run of tools that is in no piece of work.
struct ChatMade: View {
    let turn: ChatModel.Turn, model: ChatModel, page: String?
    @State private var opened = ChatOpened()

    var body: some View {
        let made = ChatWorkMade(turn, model)
        if !made.files.isEmpty || turn.pages?.isEmpty == false {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(made.drawn, id: \.item.target) {
                    ChatPageCard(page: $0, model: model)
                        .padding(.horizontal, Metrics.chatGap).padding(.bottom, Metrics.gapWide)
                }
                ForEach(made.pages, id: \.item.target) {
                    ChatPageRow(page: $0, now: $0.item.target == page, model: model).padding(
                        .horizontal, Metrics.chatGap)
                }
                ChatFileList(files: made.files, turn: turn, model: model, opened: opened)
            }
            .font(.chat(TextSize.row)).foregroundStyle(.secondary)
            .onChange(of: made.files) { before, files in
                Task { await opened.follow(before, files, of: turn, model) }
            }
        }
    }
}

/// A changed file, in ink, and the folder it is in: all of it where it fits, else its last part, else none.
private struct ChatFileName: View {
    let path: String, model: ChatModel
    var body: some View {
        let folder = model.folder(of: path), last = (folder as NSString).lastPathComponent
        ViewThatFits(in: .horizontal) {
            if !folder.isEmpty { words(folder) }
            if last != folder { words(last) }
            name.truncationMode(.middle)
        }
        .lineLimit(1)
    }
    private var name: Text { Text(verbatim: (path as NSString).lastPathComponent).foregroundStyle(.primary) }
    private func words(_ folder: String) -> some View {
        HStack(spacing: Metrics.gapWide) {
            name
            Text(verbatim: folder)
        }
    }
}

/// A file a turn changed, with how much changed in it.
struct ChatFileRow: View {
    let file: SessionTurn.Turn.File, isOpen: Bool
    /// It has a plate while its change is open, which shows elsewhere.
    var isMarked = false
    let model: ChatModel, click: () -> Void

    var body: some View {
        Button(action: click) {
            HStack(spacing: Metrics.gapWide) {
                ChatFileName(path: file.path, model: model)
                Spacer(minLength: 0)
                ChatCounts(added: file.added, removed: file.removed)
            }
            .monospacedDigit()
        }
        .buttonStyle(PointerButtonStyle())
        .background(
            Color(nsColor: isMarked && isOpen ? .fillSelected : .clear),
            in: RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous)
        )
        .padding(.horizontal, -Metrics.gapTight)   // its words stand at the edge, the plate past it
        .help(file.path)
        .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }
}

extension ChatModel {
    func opened(_ part: String) -> ChatOpened {
        if let opened = openedParts[part] { return opened }
        let opened = ChatOpened()
        openedParts[part] = opened
        return opened
    }
    /// Opens the work `turn` is a part of, for find to go there.
    func unfold(_ turn: String) {
        for case .fold(let fold) in ChatItem.all(turns, answers) where fold.hides(turn) { unfolded.insert(fold.id) }
    }
}
