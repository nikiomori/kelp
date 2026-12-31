import AppKit
import Core
import DesignKit
import KelpKit

/// A block of a turn: what find goes to.
struct ChatSpot: Hashable { var turn: String, block: Int }

/// What ⌘F in a chat found, the newest first, as in its terminal.
struct ChatFound: Equatable {
    var needle = "", spots: [ChatSpot] = [], at = -1
    /// Counts the steps, so the page goes to a match again when it is the only one.
    var steps = 0
    var spot: ChatSpot? { spots.indices.contains(at) ? spots[at] : nil }

    /// The blocks of `turns` with `needle` in the words they show, which for a translated one are its translation's.
    /// Limit: what the tools printed, and an agent's thinking, aren't looked through.
    static func spots(
        _ turns: [SessionConversation.Turn], _ needle: String, translated: [String: [ChatMarkdown.Block]] = [:]
    ) -> [ChatSpot] {
        guard !needle.isEmpty else { return [] }
        func has(_ text: String) -> Bool { text.range(of: needle, options: .caseInsensitive) != nil }
        func spots(_ blocks: [ChatMarkdown.Block], in turn: String) -> [ChatSpot] {
            blocks.enumerated().filter { has($1.words) }.map { ChatSpot(turn: turn, block: $0.offset) }
        }
        return turns.flatMap { turn -> [ChatSpot] in
            if let blocks = translated[turn.id] { return spots(blocks, in: turn.id) }
            let text = turn.role == .user ? turn.words : turn.text
            guard turn.role != .did, has(text) || turn.role == .agent && turn.printed != .plain else { return [] }
            if turn.role == .user || turn.printed == .plain { return [ChatSpot(turn: turn.id, block: 0)] }
            return spots(ChatMarkdown.blocks(turn.text, open: turn.over == false), in: turn.id)
        }.reversed()
    }
}

extension ChatModel {
    /// Looks through the whole conversation, also what isn't read into the page yet, and goes to the newest match.
    /// Limit: as far back as the daemon reads at once (`longest`), and not through words that come later.
    func search(_ needle: String) async {
        found = ChatFound(needle: needle, steps: found.steps)
        guard !needle.isEmpty else { return }
        if !loaded { await refresh() }
        var all = turns
        if canLoadEarlier, let whole = await app.quiet(SessionConversation(id: id, limit: Self.longest)) ?? nil {
            all = whole.turns
        }
        let translated = Dictionary(
            uniqueKeysWithValues: all.compactMap { turn in translation(of: turn)?.blocks.map { (turn.id, $0) } })
        let spots = await Task.detached { [all] in ChatFound.spots(all, needle, translated: translated) }.value
        guard found.needle == needle, !Task.isCancelled else { return }
        found.spots = spots
        if !spots.isEmpty { await stepFind(next: true) }
    }

    /// Goes to the next match, which is an older one, or back.
    func stepFind(next: Bool) async {
        let count = found.spots.count
        guard count > 0 else { return NSSound.beep() }
        found.at = next ? (found.at + 1) % count : (max(found.at, 0) - 1 + count) % count
        while let spot = found.spot, canLoadEarlier, !turns.contains(where: { $0.id == spot.turn }) {
            let before = limit
            await loadEarlier()
            if limit == before || failed != nil { break }
        }
        if let spot = found.spot { unfold(spot.turn) }
        found.steps += 1
    }
}

/// ⌘F over a chat: the find card, which its model answers.
@MainActor
final class ChatFinder {
    private let model: ChatModel, done: () -> Void
    private weak var view: NSView?
    private var card: FindCard?
    private var task: Task<Void, Never>?

    init(model: ChatModel, over view: NSView, done: @escaping () -> Void) {
        self.model = model
        self.view = view
        self.done = done
    }

    func perform(_ action: NSFindPanelAction?) {
        switch action {
        case .next?: run { await $0.stepFind(next: true) }
        case .previous?: run { await $0.stepFind(next: false) }
        default: shown()?.begin(nil)
        }
    }

    /// Opens the card on `needle`. A chat only just opened is read first.
    func find(_ needle: String) {
        guard let card = shown() else { return }
        card.field.stringValue = ""   // so the card searches again, though `needle` may be what it holds
        card.begin(needle)
    }

    func remove() {
        task?.cancel()
        model.found = ChatFound()
        card?.removeFromSuperview()
        card = nil
    }

    private func shown() -> FindCard? {
        if let card { return card }
        guard let view, let host = view.superview else { return nil }
        let made = FindCard()
        made.onSearch = { [weak self] needle in
            self?.task?.cancel()
            self?.run { await $0.search(needle) }
        }
        made.onStep = { [weak self] in self?.perform($0 ? .next : .previous) }
        made.onClose = { [weak self] in
            self?.task?.cancel()
            self?.model.found = ChatFound()
            self?.done()
        }
        made.float(in: host, top: view)
        card = made
        return made
    }

    private func run(_ work: @escaping @MainActor (ChatModel) async -> Void) {
        task = Task { [weak self, model] in
            await work(model)
            guard !Task.isCancelled, let card = self?.card else { return }
            card.total = model.found.needle.isEmpty ? -1 : model.found.spots.count
            card.selected = model.found.at
        }
    }
}
