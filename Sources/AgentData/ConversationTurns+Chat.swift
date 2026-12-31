import Core
import Foundation

extension ConversationTurns {
    /// The conversation as Kelp's chat view draws it, from the last bytes of its file (`ChatReader`). `cut` says the
    /// file has more before `data`, and `page` finds the artifact page a call used.
    public static func chat(
        inTail data: Data, cut: Bool, limit: Int = 64 << 10,
        page: (SessionHook.PageTouch) -> SessionConversation.Page? = { _ in nil }
    ) -> SessionConversation.Conversation {
        var chat = ChatReader()
        chat.read(data)
        return chat.conversation(cut: cut, limit: limit, page: page)
    }

    /// The tool calls in the last bytes of a conversation's file, by id.
    static func calls(in data: Data) -> [String: WorkLog.Call] {
        var log = WorkLog()
        log.read(data)
        return Dictionary(log.calls.map { ($0.id, $0) }) { first, _ in first }
    }

    static func step(_ call: WorkLog.Call) -> SessionConversation.Step {
        let detail = call.command ?? call.path ?? call.pattern ?? call.query ?? call.url ?? call.task
        let patched = call.patch.map { WorkMap.Builder.patchFiles($0).map(\.0).joined(separator: ", ") }
        let line = (detail ?? patched ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var step = SessionConversation.Step(
            tool: call.tool, detail: String(line.prefix(300)), failed: call.failed ? true : nil, id: call.id,
            pictures: call.pictures > 0 ? call.pictures : nil, waits: call.done == nil ? true : nil)
        step.notRun = call.notRun
        step.since = call.done == nil ? call.at : nil
        step.helpers = call.helpers.isEmpty ? nil : call.helpers
        return step
    }

    /// The pages a run used, each once: that it was changed, else what was last done on it. A failed call used none.
    fileprivate static func pages(
        _ calls: [WorkLog.Call], _ find: (SessionHook.PageTouch) -> SessionConversation.Page?
    ) -> [SessionConversation.Page]? {
        var pages: [SessionConversation.Page] = []
        for call in calls where !call.failed {
            guard
                let touch = SessionHook.page(
                    tool: call.tool, file: call.path, slug: call.slug, command: call.command, cwd: call.cwd),
                let page = find(touch)
            else { continue }
            if let index = pages.firstIndex(where: { $0.item.target == page.item.target }) {
                if pages[index].doing != .editing { pages[index].doing = page.doing }   // read after: still changed
            } else {
                pages.append(page)
            }
        }
        return pages.isEmpty ? nil : pages
    }

    /// The files a run changed, in the order it reached them, with the lines its calls added and removed. A failed
    /// call changed nothing, and neither did one that still waits.
    fileprivate static func files(_ edited: [String], _ calls: [WorkLog.Call]) -> [SessionTurn.Turn.File] {
        var lines: [String: (added: Int, removed: Int)] = [:], failed: Set<String> = [], worked: Set<String> = []
        for call in calls {
            let parts =
                call.patch.map(WorkMap.Builder.patchFiles) ?? call.path.map { [($0, call.added, call.removed)] } ?? []
            for (path, added, removed) in parts {
                guard !call.failed, call.done != nil else {
                    failed.insert(path)
                    continue
                }
                worked.insert(path)
                lines[path, default: (0, 0)].added += added
                lines[path, default: (0, 0)].removed += removed
            }
        }
        return edited.filter { !failed.subtracting(worked).contains($0) }.map {
            .init(path: $0, added: lines[$0]?.added ?? 0, removed: lines[$0]?.removed ?? 0)
        }
    }
}

/// Reads a chat for the chat view, a piece of its file at a time: the phone's turns, with each run of tools' calls and
/// the files they changed.
struct ChatReader: Sendable {
    private var reader = ConversationTurns.Reader(), setup = ChatSetupReader(), log = WorkLog()
    private var aims = ChatAimsReader()
    /// The plans that were finished, each with how many turns there were by then.
    private var plans: [(turns: Int, plan: [ChatAims.Phase])] = []

    init() { reader.commands = true }

    /// Whether some call has no result in what was read. Its run's line may change once it has.
    var waits: Bool { !reader.waiting.isEmpty }
    /// How much was said in what was read, in bytes.
    var said: Int { reader.turns.reduce(0) { $0 + $1.text.utf8.count } }

    /// The messages and the answers alone.
    var words: [SessionConversation.Turn] {
        zip(reader.turns, reader.sources).filter { $0.0.role != .did && !$0.0.text.isEmpty }.map { turn, source in
            .init(
                id: source.at ?? "", role: .init(rawValue: turn.role.rawValue) ?? .agent, text: turn.text,
                at: JSONL.date(source.at))
        }
    }

    /// Reads the whole lines that follow what was read before.
    mutating func read(_ data: Data) {
        log.read(data)
        reader.waiting = Set(log.calls.lazy.filter { $0.done == nil }.map(\.id))
        for line in JSONL.lines(data) {
            guard let entry = JSONL.object(line) else { continue }
            reader.read(entry)
            setup.read(entry)
            let before = aims.finished
            aims.read(entry)
            plans.removeAll { $0.turns > reader.turns.count }   // those turns were taken back
            // A reminder tells of an older list. One that is changed once it is done is still that list.
            guard let plan = aims.finished, plan != before, entry["type"] as? String != "attachment" else { continue }
            if before != nil { _ = plans.popLast() }
            plans.append((reader.turns.count, plan))
        }
    }

    /// The finished plans by the place of the turn each stays with: what the agent did last by then, or else next, for
    /// the same message. A list alone is no work, and has no line.
    private func plans(in turns: [ConversationTurns.Turn], _ sources: [ConversationTurns.Reader.Source])
        -> [Int: [ChatAims.Phase]]
    {
        var places: [Int: [ChatAims.Phase]] = [:]
        for (count, plan) in plans {
            func work(_ places: some Sequence<Int>) -> Int? {
                places.first { turns[$0].role == .did && sources[$0].note == nil || begins($0) }.flatMap {
                    begins($0) ? nil : $0
                }
            }
            func begins(_ place: Int) -> Bool { turns[place].role == .user && !sources[place].amid }
            let last = min(count, turns.count - 1)
            guard last >= 0 else { continue }
            if let place = work((0...last).reversed()) ?? work(last..<turns.count) { places[place] = plan }
        }
        return places
    }

    func conversation(
        cut: Bool, limit: Int, page: (SessionHook.PageTouch) -> SessionConversation.Page?
    ) -> SessionConversation.Conversation {
        var reader = reader
        reader.endRun()
        let kept = ConversationTurns.fitting(reader.turns, limit: limit), dropped = reader.turns.count - kept.count
        var seen: [String: Int] = [:]
        let plans = plans(in: reader.turns, reader.sources)
        let turns = zip(kept.indices, zip(kept, reader.sources.dropFirst(dropped))).map { place, read in
            let (turn, source) = read
            let base = (source.at ?? "") + turn.role.rawValue
            seen[base, default: 0] += 1
            let count = seen[base] ?? 1
            let steps = source.calls.compactMap(log.call)
            var made = SessionConversation.Turn(
                id: count == 1 ? base : "\(base)-\(count)", role: .init(rawValue: turn.role.rawValue) ?? .agent,
                text: turn.text, at: JSONL.date(source.at),
                steps: turn.role == .did && source.note == nil ? steps.map(ConversationTurns.step) : nil,
                files: turn.role == .did && source.note == nil ? ConversationTurns.files(source.edited, steps) : nil,
                pages: turn.role == .did && source.note == nil ? ConversationTurns.pages(steps, page) : nil)
            made.ended = turn.role == .agent ? JSONL.date(source.ended) : nil
            made.thought = source.thought
            made.note = source.note
            made.plan = plans[place + dropped]
            if source.note?.more == nil, let command = source.calls.first.flatMap(log.call)?.command {
                made.note?.more = ConversationTurns.rest(command, after: source.note?.text)
            }
            made.printed = source.printed
            made.deeds = source.deeds
            if steps.contains(where: { $0.done == nil }) {
                (made.asking, made.askingDeeds) = (source.asking, source.askingDeeds)
            }
            made.amid = source.amid ? true : nil
            made.over = source.over
            if source.pictures > 0 {
                made.steps = source.at.map { [.init(tool: "", detail: "", id: $0, pictures: source.pictures)] }
            }
            return made
        }
        // A long answer cut to fit has more of it to read as well.
        let whole = dropped == 0 && zip(kept, reader.turns).allSatisfy { $0.text == $1.text }
        var chat = SessionConversation.Conversation(
            turns: turns, more: cut || !whole, known: reader.known, setup: setup.dated)
        chat.aims = aims.aims
        return chat
    }
}
