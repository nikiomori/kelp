import Foundation

/// How far an agent's turn was read aloud, sentence by sentence as it is written. Code and tables are for the eye, and
/// are left out.
struct SpokenTurn {
    /// The sentences read of each text in the conversation.
    private var read: [String: Int] = [:]
    /// Those read as the agent said them, before its conversation had them.
    private var ahead: [AttributedString: Int] = [:]

    @MainActor mutating func new(_ model: ChatModel) -> [AttributedString] {
        new(model.turnNow.said, saying: model.saying, works: model.working)
    }

    /// What came since it was last asked. The last sentence waits for more while the agent `works`.
    mutating func new(_ turns: [ChatModel.Turn], saying: [String], works: Bool) -> [AttributedString] {
        var new: [AttributedString] = []
        for turn in turns {
            let all = Self.sentences(turn.text, open: works && turn.id == turns.last?.id)
            for line in all.dropFirst(read[turn.id] ?? 0) {
                if let times = ahead[line], times > 0 { ahead[line] = times - 1 } else { new.append(line) }
            }
            read[turn.id] = max(all.count, read[turn.id] ?? 0)
        }
        var here: [AttributedString: Int] = [:]
        for (index, text) in saying.enumerated() {
            for line in Self.sentences(text, open: works && index == saying.count - 1) {
                here[line, default: 0] += 1
                guard here[line, default: 0] > ahead[line] ?? 0 else { continue }
                ahead[line, default: 0] += 1
                new.append(line)
            }
        }
        if saying.isEmpty, !works { ahead = [:] }
        return new
    }

    private static func sentences(_ text: String, open: Bool) -> [AttributedString] {
        let blocks = ChatMarkdown.blocks(text, open: open)
        let all = ChatTranslation.sentences(
            blocks.filter { if case .table = $0 { false } else { true } },
            open: open && blocks.last.map { if case .table = $0 { false } else { true } } == true)
        return all.map { AttributedString($0.characters) }   // the same sentence, whatever marks it has by then
    }

    /// A sentence as it is said: of an address, its site.
    static func words(_ line: AttributedString) -> String {
        String(line.characters).replacing(/https?:\/\/(?:www\.)?([^\/\s)>]+)[^\s)>]*/) { String($0.1) }
    }
}
